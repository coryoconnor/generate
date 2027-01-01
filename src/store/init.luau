--!strict

export type Place = { put: (name: string, bytes: string) -> (), get: (name: string) -> string? }
export type Store = { digest: (bytes: string) -> string, places: { [string]: Place } }
export type Kept = { ok: true, name: string, digest: string } | { ok: false, place: string, reason: string }
export type Fetched = { ok: true, place: string, bytes: string } | { ok: false, reason: string }
export type Folder = {
	exists: (path: string) -> boolean,
	read: (path: string) -> string,
	write: (path: string, bytes: string) -> (),
	move: (from: string, to: string) -> (),
}
export type Program = {
	command: { string },
	settings: string,
	place: string,
	scratch: string,
	run: (arguments: { string }) -> { ok: boolean, stdout: string, stderr: string },
	read: (path: string) -> string,
	write: (path: string, bytes: string) -> (),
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

local function folder(root: string, host: Folder): Place
	local function reach()
		if not host.exists(root) then
			error(`{root} is not there; connect its drive, start the app that provides it, or create it once`, 0)
		end
	end
	return {
		put = function(name: string, bytes: string)
			reach()
			local saved, problem = pcall(function()
				host.write(`{root}/{name}.part`, bytes)
				if host.read(`{root}/{name}.part`) ~= bytes then error("only part of it was written", 0) end
				host.move(`{root}/{name}.part`, `{root}/{name}`)
			end)
			if not saved then error(`{root} could not take {#bytes} bytes; is it full? ({tostring(problem)})`, 0) end
		end,
		get = function(name: string): string?
			reach()
			local path = `{root}/{name}`
			return if host.exists(path) then host.read(path) else nil
		end,
	}
end

local function program(config: Program): Place
	local function start(verb: string, name: string, path: string): string
		local arguments = table.clone(config.command)
		for _, word in { verb, "--settings", config.settings, config.place, name, path } do
			table.insert(arguments, word)
		end
		local ran = config.run(arguments)
		if not ran.ok then error(string.sub(if ran.stderr ~= "" then ran.stderr else ran.stdout, -600), 0) end
		return ran.stdout
	end
	return {
		put = function(name: string, bytes: string)
			local path = `{config.scratch}/put-{string.gsub(name, "/", "-")}`
			config.write(path, bytes)
			start("put", name, path)
		end,
		get = function(name: string): string?
			local path = `{config.scratch}/get-{string.gsub(name, "/", "-")}`
			if string.find(start("get", name, path), "absent", 1, true) then return nil end
			return config.read(path)
		end,
	}
end

return table.freeze { keep = keep, fetch = fetch, folder = folder, program = program }
