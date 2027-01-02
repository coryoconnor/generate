--!strict

local crypto = require "@lute/crypto"
local fs = require "@std/fs"

local function ensure(folder: string)
	local problem: string? = nil
	for _ = 1, 20 do
		if fs.exists(folder) then return end
		local made, why = pcall(function() fs.createDirectory(folder, { makeParents = true }) end)
		problem = if made then nil else tostring(why)
	end
	if problem then error(problem, 0) end
end

local function write(path: string, bytes: string)
	local folder = string.match(path, "^(.*)/")
	if folder then ensure(folder) end
	fs.writeStringToFile(path, bytes)
end

local function move(from: string, to: string) fs.move(from, to) end

local function read(path: string): string
	local bytes = buffer.create(fs.metadata(path).size)
	local file = fs.open(path, "r")
	local at, size = 0, buffer.len(bytes)
	while at < size do
		local count = fs.readIntoBuffer(file, bytes, at, size - at, at)
		if count == 0 then break end
		at += count
	end
	fs.close(file)
	if at < size then error(`only part of {path} could be read`, 0) end
	return buffer.tostring(bytes)
end

local function digest(bytes: string): string
	local hash = crypto.digest(crypto.hash.sha256, bytes)
	local pieces: { string } = {}
	for index = 0, buffer.len(hash) - 1 do
		table.insert(pieces, string.format("%02x", buffer.readu8(hash, index)))
	end
	return table.concat(pieces)
end

local function hold(folder: string, action: () -> ())
	local lock = folder .. "/busy"
	local free, held = pcall(fs.open, lock, "x")
	if not free then
		local since = if fs.exists(lock) then read(lock) else "just now"
		error(
			`{string.match(folder, "[^/]+$")} has been worked on since {since}; if nothing is running, delete {lock}`,
			0
		)
	end
	fs.write(held, os.date "%Y-%m-%d %H:%M")
	fs.close(held)
	local done, problem = pcall(action)
	fs.remove(lock)
	if not done then error(problem, 0) end
end

return { ensure = ensure, write = write, move = move, read = read, digest = digest, hold = hold }
