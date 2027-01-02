--!strict

export type Confirmed = "arrived" | "waiting" | "unknown"
export type Arrival = Confirmed | "here"
export type Place = {
	put: (name: string, bytes: string) -> (),
	get: (name: string) -> string?,
	remove: (name: string) -> (),
	arrived: ((name: string, bytes: string) -> Confirmed)?,
}
export type Store = { digest: (bytes: string) -> string, places: { [string]: Place } }
export type Kept = { ok: true, name: string, digest: string } | { ok: false, place: string, reason: string }
export type Fetched = { ok: true, place: string, bytes: string } | { ok: false, reason: string }
export type Folder = {
	exists: (path: string) -> boolean,
	read: (path: string) -> string,
	write: (path: string, bytes: string) -> (),
	move: (from: string, to: string) -> (),
	remove: (path: string) -> (),
	free: ((path: string) -> number?)?,
	arrived: ((path: string, bytes: string) -> Confirmed)?,
}

local function nameFor(label: string, digest: string, extension: string): string
	return `{label}-{string.sub(digest, 1, 12)}.{extension}`
end

local function safe(name: string): boolean
	for part in string.gmatch(name .. "/", "([^/]*)/") do
		if not string.find(part, "^%w[%w_.-]*$") or string.find(part, "..", 1, true) then return false end
	end
	return true
end

local function keep(store: Store, bytes: string, label: string, extension: string, places: { string }): Kept
	local digest = store.digest(bytes)
	local name = nameFor(label, digest, extension)
	local function refuse(place: string, reason: string): Kept return { ok = false, place = place, reason = reason } end
	if #places == 0 then return refuse("", "name at least one place") end
	if not safe(name) then return refuse("", `{name} is not a file name to keep`) end
	for _, where in places do
		local place = store.places[where]
		if place == nil then return refuse(where, `the settings name no place {where}`) end
		local done, problem = pcall(function()
			if place.get(name) == nil then place.put(name, bytes) end
			local stored = place.get(name)
			if stored == nil then error(`{name} did not arrive`, 0) end
			if store.digest(stored) ~= digest then
				error(`{name} is there with other bytes; look at it, then move it away`, 0)
			end
		end)
		if not done then return refuse(where, tostring(problem)) end
	end
	return { ok = true, name = name, digest = digest }
end

local function fetch(store: Store, name: string, digest: string, places: { string }): Fetched
	if not safe(name) then return { ok = false, reason = `{name} is not the name of a kept file` } end
	local said: { string } = {}
	for _, where in places do
		local place = store.places[where]
		local got, bytes = pcall(function(): string? return if place then place.get(name) else nil end)
		if got and bytes and store.digest(bytes) == digest then return { ok = true, place = where, bytes = bytes } end
		local why = if not got then tostring(bytes) elseif bytes then "its bytes changed" else "not there"
		table.insert(said, `{where}: {why}`)
	end
	return { ok = false, reason = `{name} cannot be fetched ({table.concat(said, "; ")})` }
end

local function arrival(store: Store, name: string, bytes: string, where: string): Arrival
	local place = store.places[where]
	if place == nil then return "unknown" end
	local arrived = place.arrived
	if arrived == nil then return "here" end
	local told, answer = pcall(arrived, name, bytes)
	return if told and (answer == "arrived" or answer == "waiting") then answer else "unknown"
end

local function remove(store: Store, name: string, digest: string, where: string, preview: boolean?): string?
	local place = store.places[where]
	if place == nil then return `the settings name no place {where}` end
	if not safe(name) then return `{name} is not the name of a kept file` end
	local done, problem = pcall(function()
		local bytes = place.get(name)
		if bytes == nil then return end
		if store.digest(bytes) ~= digest then error(`{name} has other bytes, so it was left alone`, 0) end
		if not preview then place.remove(name) end
	end)
	return if done then nil else tostring(problem)
end

local function megabytes(bytes: number): string return string.format("%.1f MB", bytes / 1e6) end

local function folder(root: string, host: Folder): Place
	local arrived = host.arrived
	local function reach()
		if not host.exists(root) then
			error(`{root} is not there; connect its drive, start the app that provides it, or create it once`, 0)
		end
	end
	return {
		put = function(name: string, bytes: string)
			reach()
			local free = if host.free then host.free(root) else nil
			if free and free < #bytes then
				error(`{root} has {megabytes(free)} free and {name} is {megabytes(#bytes)}; make room there first`, 0)
			end
			local saved, problem = pcall(function()
				host.write(`{root}/{name}.part`, bytes)
				if host.read(`{root}/{name}.part`) ~= bytes then error("only part of it was written", 0) end
				host.move(`{root}/{name}.part`, `{root}/{name}`)
			end)
			if not saved then
				pcall(host.remove, `{root}/{name}.part`)
				error(`{root} could not take {#bytes} bytes; is it full? ({tostring(problem)})`, 0)
			end
		end,
		get = function(name: string): string?
			reach()
			local path = `{root}/{name}`
			return if host.exists(path) then host.read(path) else nil
		end,
		remove = function(name: string)
			reach()
			host.remove(`{root}/{name}`)
		end,
		arrived = if arrived
			then function(name: string, bytes: string): Confirmed return arrived(`{root}/{name}`, bytes) end
			else nil,
	}
end

return table.freeze { keep = keep, fetch = fetch, arrival = arrival, remove = remove, folder = folder }
