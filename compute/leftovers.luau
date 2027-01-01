--!strict

local fs = require "@std/fs"
local Validation = require "../src/core/validation"
local Workflow = require "../src/workflow"

local QUIET = 30
local OWN = Validation.words "work.json brief.json receipt.json manifest.json settings.txt scratch busy"

local function megabytes(bytes: number): string return string.format("%.1f MB", bytes / 1e6) end

local function sizeOf(path: string): number
	local about = fs.metadata(path)
	if about.type ~= "dir" then return about.size end
	local total = 0
	for _, entry in fs.listDirectory(path) do
		total += sizeOf(`{path}/{entry.name}`)
	end
	return total
end

local function files(folder: string, work: Workflow.Work)
	local known = table.clone(OWN)
	for _, item in Workflow.items(work) do
		for _, file in item.made.files do
			local artifact = file.artifact
			local locator = artifact.locator or ""
			local inside = string.sub(locator, 1, #folder + 1) == folder .. "/"
			local name = if inside
				then string.sub(locator, #folder + 2)
				else string.match(locator, "([^/\\]+)$") or artifact.id
			known[string.match(name, "^[^/]+") or name] = true
			local where = table.clone(item.places)
			if fs.exists(`{folder}/{name}`) then table.insert(where, 1, "here") end
			local at = if #where > 0 then table.concat(where, ", ") else "nowhere"
			print(`  {item.standing}  {name}  {megabytes(artifact.byteCount or 0)}  {at}`)
		end
	end
	for _, entry in fs.listDirectory(folder) do
		local path = `{folder}/{entry.name}`
		if entry.name == "scratch" then print(`  working copies  {megabytes(sizeOf(path))}`) end
		if not known[entry.name] then print(`  unknown  {entry.name}  {megabytes(sizeOf(path))}  here`) end
	end
end

local function standing(work: Workflow.Work, now: number): string
	local last, stopped = 0, Workflow.stopped(work)
	for _, event in work.events do
		if event.type == "made" or event.type == "decided" then last = math.max(last, event.at) end
	end
	local unfinished: string? = nil
	local places: { [Workflow.Made]: { string } } = {}
	for _, item in Workflow.items(work) do
		places[item.made] = item.places
	end
	for _, view in Workflow.views(work) do
		if unfinished or stopped then continue end
		for _, place in view.step.keep do
			if view.chosen == nil or table.find(places[view.chosen] or {}, place) then continue end
			unfinished = `the original of {view.step.id} is not in {place} yet`
		end
		if view.status == "done" then continue end
		unfinished = `unfinished at {view.step.id}`
		if view.status == "review" then unfinished = `waiting for {view.step.review or "anyone"} at {view.step.id}` end
	end
	local state = unfinished or if stopped then "stopped" else "done"
	if last == 0 then return state .. ", nothing made" end
	local days = math.max(0, math.floor((now - last / 1e6) / 86400))
	local age = if days == 0 then "today" elseif days == 1 then "1 day ago" else `{days} days ago`
	return `{state}, {age}` .. if unfinished and days >= QUIET then "; abandoned? go on with it or stop it" else ""
end

local function list(root: string, open: (folder: string) -> Workflow.Work, now: number)
	if not fs.exists(root) then return print(`there is no work in {root}`) end
	for _, entry in fs.listDirectory(root) do
		if entry.type ~= "dir" then continue end
		local folder = `{root}/{entry.name}`
		local said = "no work was saved here"
		if fs.exists(folder .. "/work.json") then
			local read, work = pcall(open, folder)
			said = if read then standing(work, now) else `unreadable: {work}`
		end
		print(`{entry.name}: {said}, {megabytes(sizeOf(folder))}`)
	end
end

local function removals(found: { Workflow.Removal }, left: { Workflow.Item }, applied: boolean)
	local total = 0
	for _, removal in found do
		local at = if removal.place then `{removal.place}: {removal.path}` else removal.path
		print(`  {removal.why}  {at}  {removal.problem or megabytes(removal.bytes)}`)
		if removal.problem == nil then
			total += removal.bytes
		end
	end
	print(`{if applied then "removed" else "nothing is removed yet; --yes removes"} {megabytes(total)}`)
	for _, item in left do
		if #item.places == 0 or item.standing == "used" then continue end
		local where = table.concat(item.places, ", ")
		print(`  {item.standing} original of {item.made.step} {item.made.number} is in {where}; --originals removes it`)
	end
end

return { files = files, list = list, removals = removals }
