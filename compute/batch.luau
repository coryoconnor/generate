--!strict

local fs = require "@std/fs"
local json = require "@std/json"
local task = require "@std/task"
local Compute = require "../src/compute"
local Files = require "./files"
local Generate = require "../src/core"
local Json = require "../src/core/ordered-json"
local Validation = require "../src/core/validation"
local Workflow = require "../src/workflow"

export type Asked = { workflow: string, order: Workflow.Order }
export type Answer = { seen: number?, decision: Workflow.Decision }
export type Host = {
	read: (path: string) -> { [string]: unknown },
	write: (path: string, bytes: string) -> (),
	recall: (ids: { string }) -> (),
	check: (asked: Asked) -> Workflow.Work,
	hold: (folder: string, action: () -> ()) -> (),
	begin: (folder: string, asked: Asked) -> Workflow.Work,
	stored: (folder: string) -> Workflow.Work,
	decide: (folder: string, work: Workflow.Work, decision: Workflow.Decision) -> Workflow.Work,
	advance: (folder: string, work: Workflow.Work, name: string) -> Workflow.Progress,
	start: () -> () -> { string },
	finish: (folder: string, work: Workflow.Work) -> (),
	criteria: (folder: string, work: Workflow.Work) -> string?,
}
type Run = (arguments: { string }) -> Compute.Ran
type Version = { number: number, files: { string } }
type Row = {
	id: string,
	state: string,
	step: string?,
	who: string?,
	reason: string?,
	seen: number?,
	criteria: string?,
	versions: { Version }?,
	files: { string }?,
	waited: number,
	seconds: number,
	costMicros: number,
}

local ACTIONS: { [string]: Workflow.Action } =
	{ approve = "approve", again = "again", change = "change", drop = "drop", stop = "stop" }
local FIELDS = Validation.words "workflow id words seed metres ask"

local function listed(value: unknown, path: string): { { [string]: unknown } }
	if type(value) ~= "table" then error(`{path} has no list of orders`, 0) end
	local result: { { [string]: unknown } } = {}
	for index, item in value do
		local fields = Validation.object(item)
		if fields == nil then error(`{path}: order {tostring(index)} is not an object`, 0) end
		table.insert(result, fields)
	end
	if #result == 0 then error(`{path} has no orders`, 0) end
	return result
end

local function asks(value: unknown, label: string): { [string]: Workflow.Fields }
	local result: { [string]: Workflow.Fields } = {}
	local given = if value == nil then {} else Validation.object(value)
	if given == nil then error(`{label}: ask is not an object`, 0) end
	for step, fields in given do
		result[step] = Validation.object(fields) or error(`{label}: ask {step} is not an object`, 0)
	end
	return result
end

local function numberOf(value: unknown, label: string): number?
	if value ~= nil and type(value) ~= "number" then error(`{label} is not a number`, 0) end
	return value
end

local function orders(host: Host, path: string): { Asked }
	local result: { Asked }, seen: { [string]: boolean } = {}, {}
	local ids: { string } = {}
	for index, fields in listed(host.read(path).orders, path) do
		local id, words, workflow = fields.id, fields.words, fields.workflow
		if type(id) ~= "string" or type(words) ~= "string" or type(workflow) ~= "string" then
			error(`{path}: order {index} needs text for workflow, id and words`, 0)
		end
		local label = `{path}: {id}`
		for field in fields do
			if not FIELDS[field] then error(`{label} has an unknown field {field}`, 0) end
		end
		if seen[string.lower(id)] then error(`{label} is there twice`, 0) end
		seen[string.lower(id)] = true
		local asked: Asked = {
			workflow = workflow,
			order = {
				id = id,
				words = words,
				seed = numberOf(fields.seed, `{label}: seed`),
				metres = numberOf(fields.metres, `{label}: metres`),
				ask = asks(fields.ask, label),
			},
		}
		table.insert(result, asked)
		table.insert(ids, id)
	end
	host.recall(ids)
	for _, asked in result do
		local valid, problem = pcall(host.check, asked)
		if not valid then error(`{path}: {asked.order.id}: {problem}`, 0) end
	end
	return result
end

local function answers(host: Host, path: string, decide: Workflow.Decision, known: { Asked }): { [string]: Answer }
	local result: { [string]: Answer } = {}
	for _, fields in listed(host.read(path).orders, path) do
		if fields.action == nil then continue end
		local id, step = tostring(fields.id), fields.step
		local action = ACTIONS[tostring(fields.action)]
		if action == nil then error(`{path}: {id}: {tostring(fields.action)} is not a decision`, 0) end
		if type(step) ~= "string" then error(`{path}: {id} names no step`, 0) end
		local there = false
		for _, asked in known do
			there = there or asked.order.id == id
		end
		if not there or result[id] then error(`{path}: {id} is not one of the orders, or is answered twice`, 0) end
		local seen = numberOf(fields.seen, `{path}: {id}: seen`)
		if seen == nil then error(`{path}: {id} lost its \`seen\`, which keeps an answer from counting twice`, 0) end
		local decision = table.clone(decide)
		decision.step, decision.action = step, action
		decision.number = numberOf(fields.number, `{path}: {id}: number`)
		decision.ask = if fields.ask == nil then nil else Validation.object(fields.ask)
		decision.note = if type(fields.note) == "string" then fields.note else decide.note
		result[id] = { seen = seen, decision = decision }
	end
	return result
end

local function same(work: Workflow.Work, asked: Asked, fresh: Workflow.Work): boolean
	local function facts(order: Workflow.Order): string
		return Generate.canonical {
			words = order.words,
			seed = order.seed,
			metres = order.metres,
			ask = order.ask or {},
		}
	end
	return work.workflow.name == asked.workflow and facts(work.order) == facts(fresh.order)
end

local function filesOf(made: Workflow.Made): { string }
	local result: { string } = {}
	for index, file in made.files do
		result[index] = file.artifact.locator or file.artifact.id
	end
	return result
end

local function describe(host: Host, folder: string, progress: Workflow.Progress, row: Row)
	local work = progress.work
	row.state = progress.state
	if progress.state == "waiting" or progress.state == "failed" then
		row.step, row.reason = progress.step, progress.reason
	end
	if progress.state == "waiting" then
		row.who = progress.who
		if progress.who ~= "maker" then
			row.seen, row.criteria, row.versions = #work.events, host.criteria(folder, work), {}
		end
	end
	local versions: { Version } = {}
	for _, view in Workflow.views(work) do
		if view.step.judges == nil and view.chosen then row.files = filesOf(view.chosen) end
		if view.step.id ~= row.step then continue end
		for _, made in view.candidates do
			table.insert(versions, { number = made.number, files = filesOf(made) })
		end
	end
	if row.versions then row.versions = versions end
	if row.state ~= "done" then row.files = nil end
end

local function dollars(micros: number): string return string.format("$%.2f", micros / 1e6) end

local function report(rows: { Row }, seconds: number, path: string)
	local cost, worked = 0, 0
	local count: { [string]: number } = {}
	local sets: { [string]: { Row } }, order: { string } = {}, {}
	for _, row in rows do
		cost += row.costMicros
		worked += row.seconds
		count[row.state] = (count[row.state] or 0) + 1
		if row.versions then
			local name = `{row.step} waits for {row.who}`
			if sets[name] == nil then
				sets[name] = {}
				table.insert(order, name)
			end
			table.insert(sets[name], row)
			continue
		end
		local about = `{row.id}: {row.state}, {math.round(row.waited)} s, {dollars(row.costMicros)}`
		if row.files then
			about ..= ", " .. table.concat(row.files, ", ")
		end
		if row.reason then
			about ..= `, {row.step or "before the first step"}: {row.reason}`
		end
		print(about)
	end
	for _, name in order do
		print(`{#sets[name]} to look at, {name}:`)
		for _, row in sets[name] do
			print(`  {row.id}, {math.round(row.waited)} s, {dollars(row.costMicros)}`)
			if row.reason and row.criteria then print(`   judge it by: {row.criteria}`) end
			for _, version in row.versions or {} do
				print(`    {version.number}  {table.concat(version.files, ", ")}`)
			end
		end
	end
	if #order > 0 then print(`to answer them together, give each an \`action\` in {path}, and pass it as --answers`) end
	local parts: { string } = {}
	for _, state in { "done", "waiting", "stopped", "failed" } do
		if count[state] then table.insert(parts, `{count[state]} {state}`) end
	end
	print(
		`{table.concat(parts, ", ")}; {math.round(seconds)} s for {math.round(worked)} s of work; {dollars(cost)} for what was made`
	)
end

local function runner(run: Run, python: string, here: string, folder: string): (Run, () -> { string })
	local stopped: string? = nil
	local count = 0
	local ready: { [string]: Compute.Ran | "asking" } = {}
	local last = 0
	local function beat()
		last = os.time()
		Files.write(folder .. "/alive", tostring(last))
	end
	local jobs = here .. "/run.py"
	local heard, listening = 0, false
	local notes: { string } = {}
	local function note(text: string)
		for _, found in Files.notes(text) do
			table.insert(notes, found)
		end
	end
	local function listen()
		while listening do
			task.wait(0.05)
		end
		listening = true
		local there, text = pcall(Files.read, folder .. "/said")
		for line in string.gmatch(if there then string.sub(text, heard + 1) else "", "([^\n]*)\n") do
			heard += #line + 1
			local text = string.gsub(line, "\r$", "")
			if string.find(text, "^waiting: ") then print(text) end
			note(text)
		end
		listening = false
	end
	beat()
	task.spawn(function()
		local ran, result = pcall(run, { python, here .. "/serve.py", folder })
		local why = if not ran then tostring(result) elseif result.stderr ~= "" then result.stderr else result.stdout
		stopped = `the program that runs the jobs stopped: {string.sub(why, -600)}`
	end)
	task.spawn(function()
		while stopped == nil and not fs.exists(folder .. "/stop") do
			if os.time() - last >= 5 then beat() end
			listen()
			task.wait(0.2)
		end
	end)
	local function one(arguments: { string }): Compute.Ran
		count += 1
		local name = `{folder}/{count}`
		Files.write(name .. ".new", Json.value(table.move(arguments, 3, #arguments, 1, {})))
		fs.move(name .. ".new", name .. ".ask")
		while not fs.exists(name .. ".done") do
			if stopped then return { ok = false, stdout = "", stderr = tostring(stopped) } end
			task.wait(0.2)
		end
		local said = Validation.object(json.deserialize(Files.read(name .. ".done")))
		if said == nil then return { ok = false, stdout = "", stderr = "the runner gave no answer" } end
		note(tostring(said.stdout))
		return { ok = said.ok == true, stdout = tostring(said.stdout), stderr = tostring(said.stderr) }
	end
	local busy = false
	local function alone(arguments: { string }): Compute.Ran
		while busy do
			task.wait(0.1)
		end
		busy = true
		local ran, result = pcall(run, arguments)
		busy = false
		return if ran then result else { ok = false, stdout = "", stderr = tostring(result) }
	end
	local function asked(arguments: { string }): Compute.Ran
		if arguments[2] ~= jobs then return alone(arguments) end
		if arguments[#arguments] ~= "--ready" then return one(arguments) end
		local key = table.concat(arguments, "\0")
		if ready[key] == nil then
			ready[key] = "asking"
			ready[key] = alone(arguments)
		end
		while true do
			local answer = ready[key]
			if type(answer) == "table" then return answer end
			task.wait(0.05)
		end
	end
	local function finish(): { string }
		Files.write(folder .. "/stop", "")
		while stopped == nil do
			task.wait(0.1)
		end
		listen()
		pcall(function() fs.removeDirectory(folder, { recursive = true }) end)
		return notes
	end
	return asked, finish
end

local function run(host: Host, root: string, path: string, answered: string?, decide: Workflow.Decision): boolean
	local all = orders(host, path)
	local given: { [string]: Answer } = if answered then answers(host, answered, decide, all) else {}
	local name = string.match(path, "([^/\\]+)$") or path
	local file = `{root}/{string.gsub(name, "%.json$", "")}.batch.json`
	if answered == nil and fs.exists(file) then
		for _, fields in listed(host.read(file).orders, file) do
			if fields.action == nil then continue end
			error(`{file} has answers in it; pass it as --answers, or delete it to leave them out`, 0)
		end
	end
	local rows: { Row }, left, began = {}, #all, os.time()
	local function one(asked: Asked, row: Row)
		local folder = `{root}/{row.id}`
		host.hold(folder, function()
			local work: Workflow.Work
			if fs.exists(folder .. "/work.json") then
				work = host.stored(folder)
				if not same(work, asked, host.check(asked)) then
					error("it was begun from another order; change it with `change`, or use a new id", 0)
				end
			else
				work = host.begin(folder, asked)
			end
			local before, answer, unused = #work.events, given[row.id], nil
			if answer and answer.seen ~= before then
				print(`{row.id}: it has moved on since that answer, which is not used again`)
			elseif answer then
				local decided, result = pcall(host.decide, folder, work, answer.decision)
				if decided then
					work = result
				else
					unused = `the answer was not taken: {result}`
				end
			end
			local counted: { [string]: boolean } = {}
			local progress = host.advance(folder, work, row.id)
			for index = before + 1, #progress.work.events do
				local event = progress.work.events[index]
				if event.type ~= "made" then continue end
				if not counted[`{event.step} {event.at}`] then
					row.seconds += event.seconds
				end
				counted[`{event.step} {event.at}`] = true
				row.costMicros += event.costMicros
			end
			describe(host, folder, progress, row)
			if progress.state == "done" then host.finish(folder, progress.work) end
			if unused then
				row.state, row.reason, row.versions = "failed", unused, nil
				row.step = answer.decision.step
			end
		end)
	end
	local finish = host.start()
	for index, asked in all do
		local row: Row = { id = asked.order.id, state = "failed", waited = 0, seconds = 0, costMicros = 0 }
		rows[index] = row
		task.spawn(function()
			local ran, problem = pcall(one, asked, row)
			if not ran then
				row.state, row.reason = "failed", tostring(problem)
			end
			row.waited = os.time() - began
			left -= 1
		end)
	end
	while left > 0 do
		task.wait(0.1)
	end
	local notes = finish()
	local saved, problem = pcall(host.write, file, Json.value { orders = rows } .. "\n")
	report(rows, os.time() - began, file)
	for _, note in notes do
		print(`look at this: {note}`)
	end
	if not saved then error(problem, 0) end
	for _, row in rows do
		if row.state == "failed" then return false end
	end
	return true
end

return { run = run, runner = runner }
