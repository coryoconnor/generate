--!strict

local crypto = require "@lute/crypto"
local fs = require "@std/fs"
local GoogleDrive = require "../src/store/google-drive"
local Store = require "../src/store"

local LARGEST = 2 ^ 30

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

local function whole(size: number, take: (buffer, number, number) -> number): string
	local bytes, at = buffer.create(size + 1), 0
	while true do
		local count = take(bytes, at, buffer.len(bytes) - at)
		if count == 0 then return buffer.readstring(bytes, 0, at) end
		at += count
		if at < buffer.len(bytes) then continue end
		local larger = buffer.create(if at < LARGEST then math.min(at * 2, LARGEST) else at * 2)
		buffer.copy(larger, 0, bytes)
		bytes = larger
	end
end

local function read(path: string): string
	local file = fs.open(path, "r")
	local function take(bytes: buffer, at: number, room: number): number
		return fs.readIntoBuffer(file, bytes, at, room, at)
	end
	local done, result = pcall(function(): string return whole(fs.metadata(path).size, take) end)
	fs.close(file)
	return if done then result else error(`{path}: {result}`, 0)
end

local function stream(path: string, name: string): string
	local found, text = pcall(read, `{path}:{name}`)
	return if found then text else ""
end

local function hex(hash: buffer): string
	local pieces: { string } = {}
	for index = 0, buffer.len(hash) - 1 do
		table.insert(pieces, string.format("%02x", buffer.readu8(hash, index)))
	end
	return table.concat(pieces)
end

local function digest(bytes: string): string return hex(crypto.digest(crypto.hash.sha256, bytes)) end

local function md5(bytes: string): string return hex(crypto.digest(crypto.hash.md5, bytes)) end

local function onDrive(path: string, bytes: string): Store.Confirmed
	local id, note = stream(path, "user.drive.id"), stream(path, "user.drive.itemprotostr")
	return GoogleDrive.arrival(id, note, md5(bytes))
end

local function notes(said: string): { string }
	local result: { string } = {}
	for note in string.gmatch("\n" .. (string.gsub(said, "\r", "")), "\nat the end: ([^\n]*)") do
		table.insert(result, note)
	end
	return result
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

return {
	ensure = ensure,
	write = write,
	move = move,
	read = read,
	whole = whole,
	digest = digest,
	md5 = md5,
	onDrive = onDrive,
	notes = notes,
	hold = hold,
}
