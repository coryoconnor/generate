--!strict

local fs = require "@std/fs"
local json = require "@std/json"
local process = require "@std/process"
local system = require "@std/system"
local luteProcess = require "@lute/process"
local Batch = require "./batch"
local Compute = require "../src/compute"
local Files = require "./files"
local Generate = require "../src/core"
local Image = require "../src/image"
local Json = require "../src/core/ordered-json"
local Leftovers = require "./leftovers"
local Store = require "../src/store"
local Validation = require "../src/core/validation"
local Workflow = require "../src/workflow"

local USAGE = [[usage: lute run compute/make.luau <command> [options]

  new <workflow> <id> "<words>" [name=value]...   start, and go on to the first pause
  run <id>                                        go on to the next pause
  show <id>                                       say where it stands
  approve <id> <step> <number> --by NAME          accept one, and go on
  again <id> <step> --by NAME                     make more of the same
  change <id> <step> name=value... --by NAME      change something, and make it again
  drop <id> <step> <number> --by NAME             set one aside
  stop <id> --by NAME                             stop here; any other decision goes on
  adopt <id>                                      take the steps that the settings have now
  batch <orders.json>                             start or go on with many at once
  list                                            say where all the work stands, and its size
  files <id>                                      say what each file is for, and where it is
  arrivals [id]                                   say which originals have not arrived, and since when
  tidy <id>                                       say what is no longer needed; --yes removes it

  name=value is seed=7, metres=1.2, or a number of one step such as finish.faces=5000
  --settings FILE   the settings (compute/quick.json); later commands remember it
  --made FOLDER     where the work goes (made)
  --python PROGRAM  the Python that runs the jobs (python)
  --note TEXT       why
  --independent     the one who decides did not make it
  --blind           they decided without knowing who or what made it
  --answers FILE    the decisions for a batch, with --by NAME
  --unlock          nothing else is running, so a batch may take over work left by a crash
  --yes             let tidy remove what it lists
  --originals       let tidy include kept originals that are no longer used]]

local ensure, write, move, read, digest, hold =
	Files.ensure, Files.write, Files.move, Files.read, Files.digest, Files.hold

local words: { string }, options: { [string]: string } = {}, {}
local script = string.gsub(luteProcess.args[1] or "compute/make.luau", "\\", "/")
local HERE = string.match(script, "^(.*)/[^/]*$") or "."
local KNOWN = Validation.words "settings made python note by answers"
local FLAGS = Validation.words "independent blind yes originals unlock"
local function parse()
	local index = 2
	while index <= #luteProcess.args do
		local word = luteProcess.args[index]
		local option = string.match(word, "^%-%-(%w+)$")
		if option and FLAGS[option] then
			options[option] = "yes"
		elseif option then
			local value = luteProcess.args[index + 1]
			if not KNOWN[option] or value == nil then error(USAGE, 0) end
			options[option] = value
			index += 1
		else
			table.insert(words, word)
		end
		index += 1
	end
end

local function runOne(arguments: { string }): Compute.Ran
	local ran = process.run(arguments)
	for _, note in Files.notes(ran.stdout) do
		print(`look at this: {note}`)
	end
	return { ok = ran.ok, stdout = ran.stdout, stderr = ran.stderr }
end

local run, shared = runOne, false

local function decoded(path: string): { [string]: unknown }
	if not fs.exists(path) then error(`{path} does not exist`, 0) end
	local valid, value = pcall(json.deserialize, (string.gsub(read(path), "^\239\187\191", "")))
	local fields = if valid then Validation.object(value) else nil
	if fields == nil then error(`{path} is not a JSON object`, 0) end
	return fields
end

local settingsPath, root, python = HERE .. "/quick.json", "made", "python"

local function home(path: string): string
	local rest = string.match(path, "^~(.*)$")
	return if rest then string.gsub(tostring(process.homedir()), "\\", "/") .. rest else path
end

local function privateFile(): string return (string.gsub(settingsPath, "[^/\\]+$", "local.json")) end

local function named(part: string): { [string]: { [string]: unknown } }
	local merged: { [string]: { [string]: unknown } } = {}
	local private = privateFile()
	local own = if fs.exists(private) then decoded(private) else {}
	for _, group in { decoded(settingsPath)[part], if part == "services" then own else own[part] } do
		for name, value in Validation.object(group) or {} do
			if part == "services" and name == "store" then continue end
			local fields = Validation.object(value)
			if fields == nil then error(`{name} has no settings`, 0) end
			local one = merged[name] or {}
			for field, item in fields do
				one[field] = item
			end
			merged[name] = one
		end
	end
	return merged
end

local function free(path: string): number?
	local ask = "import shutil, sys; room = shutil.disk_usage(sys.argv[1]); print(room.free if room.total else '')"
	local ran, answer = pcall(runOne, { python, "-c", ask, path })
	return if ran and answer.ok then tonumber((string.gsub(answer.stdout, "%s", ""))) else nil
end

local function store(): Store.Store
	local places: { [string]: Store.Place } = {}
	for name, place in named "store" do
		local where = place.folder
		if place.connector ~= "folder" then
			error(`the place {name} is not a folder, and nothing else keeps files`, 0)
		end
		if type(where) ~= "string" then error(`the place {name} names no folder`, 0) end
		if place.confirm ~= nil and place.confirm ~= "google-drive" then
			error(`the place {name} can confirm only with google-drive`, 0)
		end
		places[name] = Store.folder(home(where), {
			exists = fs.exists,
			read = read,
			write = write,
			move = move,
			remove = fs.remove,
			free = free,
			arrived = if place.confirm then Files.onDrive else nil,
		})
	end
	return { digest = digest, places = places }
end

local function configFor(folder: string, name: string?): Workflow.Config
	local host: Compute.Host = { run = run, write = write, read = read, digest = digest, decode = json.deserialize }
	local found: string? = nil
	for name, service in named "services" do
		local own = service.blender
		if (service.connector or name) ~= "desktop" or type(own) ~= "string" then continue end
		if found and found ~= own then
			error("two services on this computer name a different `blender`; name one", 0)
		end
		found = own
	end
	local command = { python, HERE .. "/run.py" }
	if shared then table.insert(command, "--shared") end
	local makers = Workflow.compute {
		command = command,
		settings = settingsPath,
		private = privateFile(),
		scratch = folder .. "/scratch",
		host = host,
	}
	local config: Workflow.Config = {
		folder = folder,
		makers = makers,
		store = store(),
		read = read,
		write = write,
		digest = digest,
		exists = fs.exists,
		remove = fs.remove,
		now = function(): number return os.time() * 1e6 end,
		tell = function(step: string, text: string) print(`{if name then name .. " " else ""}{step}: {text}`) end,
		save = function(work: Workflow.Work)
			for _, name in { "/manifest.json", "/receipt.json" } do
				if fs.exists(folder .. name) then fs.remove(folder .. name) end
			end
			write(folder .. "/work.json.new", Workflow.encode(work))
			fs.move(folder .. "/work.json.new", folder .. "/work.json")
		end,
	}
	makers.recipe =
		Workflow.recipe(config, { binary = found or "blender", scratch = folder .. "/scratch", host = host })
	makers.resize = Workflow.resize(config, { codec = Image.png, digest = digest })
	return config
end

local function briefOf(folder: string, workflow: Workflow.Workflow): Workflow.Briefed?
	local path = folder .. "/brief.json"
	if not fs.exists(path) then return nil end
	local saved = decoded(path)
	local id, text = tostring(saved.id), tostring(saved.words)
	local briefed, invalid = Workflow.brief(workflow, saved.brief, id, text, digest)
	if briefed == nil then error(invalid, 0) end
	return briefed
end

local function writeReceipt(folder: string, work: Workflow.Work)
	local briefed = briefOf(folder, work.workflow)
	if briefed == nil then return end
	local receipt =
		Workflow.receipt(work, briefed.brief, { host = "generate-make", environment = { settings = settingsPath } })
	write(folder .. "/receipt.json", Json.value(receipt) .. "\n")
	if receipt.status ~= "accepted" then error(`the receipt is {receipt.status}, so nothing can be delivered`, 0) end
	local deliverable: { string } = {}
	for _, artifact in receipt.artifacts do
		if artifact.semanticId then table.insert(deliverable, artifact.id) end
	end
	write(folder .. "/manifest.json", Json.value(Generate.manifest(receipt, deliverable)) .. "\n")
	print(`approved for delivery: {folder}/manifest.json`)
end

local function values(from: number): { [string]: unknown }
	local result: { [string]: unknown } = {}
	for index = from, #words do
		local name, value = string.match(words[index], "^([%w_.-]+)=(.*)$")
		if name == nil or value == nil then error(`{words[index]} is not name=value`, 0) end
		local valid, parsed = pcall(json.deserialize, value)
		local last = string.match(name, "([%w_]+)$")
		result[name] = if valid and last ~= "words" and last ~= "prompt" then parsed else value
	end
	return result
end

local function report(work: Workflow.Work)
	local cost = 0
	for _, event in work.events do
		if event.type == "made" then
			cost += event.costMicros
		end
	end
	print(`{work.order.id} ({work.workflow.name}): {work.order.words}, ${string.format("%.2f", cost / 1e6)} so far`)
	for _, view in Workflow.views(work) do
		print(`  {view.step.id}: {view.status}`)
		for _, made in view.candidates do
			local mark = if view.chosen and view.chosen.number == made.number then "*" else " "
			for _, file in made.files do
				print(`   {mark}{made.number}  {file.artifact.locator or file.artifact.id}`)
			end
		end
	end
end

local function advanced(folder: string, work: Workflow.Work, name: string?): Workflow.Progress
	local progress = Workflow.advance(configFor(folder, name), work)
	local scratch = folder .. "/scratch"
	if progress.state ~= "failed" and fs.exists(scratch) then fs.removeDirectory(scratch, { recursive = true }) end
	return progress
end

local function goOn(folder: string, work: Workflow.Work)
	local progress = advanced(folder, work)
	report(progress.work)
	if progress.state == "failed" then
		error(`{progress.step} failed: {progress.reason}\nonce that is put right, go on with: run {work.order.id}`, 0)
	end
	if progress.state == "waiting" then
		print(`waiting: {progress.reason}`)
		local briefed = briefOf(folder, work.workflow)
		if briefed and progress.who ~= "maker" then print(`judge it by: {briefed.criteria}`) end
	else
		if progress.state == "done" then writeReceipt(folder, progress.work) end
		print(progress.state)
	end
end

local function workflowNamed(name: string): Workflow.Workflow
	local workflows = Validation.object(decoded(settingsPath).workflows) or {}
	if workflows[name] == nil then error(`{settingsPath} has no workflow {name}`, 0) end
	local workflow, invalid = Workflow.read(name, workflows[name])
	if workflow == nil then error(invalid, 0) end
	return workflow
end

local function begin(folder: string, name: string, order: Workflow.Order): Workflow.Work
	local id, text = order.id, order.words
	if fs.exists(folder .. "/work.json") then error(`{id} is already there; use run, show, again or change`, 0) end
	local workflow = workflowNamed(name)
	local given = (Validation.object(decoded(settingsPath).briefs) or {})[name]
	local briefed: Workflow.Briefed? = nil
	if given == nil and fs.exists(folder .. "/brief.json") then fs.remove(folder .. "/brief.json") end
	if given ~= nil then
		write(folder .. "/brief.json", json.serialize { id = id, words = text, brief = given })
		briefed = briefOf(folder, workflow)
	end
	local draft = table.clone(order)
	draft.rights = if briefed then briefed.rights else nil
	draft.briefFingerprint = if briefed then Generate.briefFingerprint(briefed.brief) else nil
	draft.mark = string.sub(digest(`{folder} {os.time()} {os.clock()} {math.random()}`), 1, 8)
	local work, refused = Workflow.open(workflow, draft)
	if work == nil then error(refused, 0) end
	configFor(folder).save(work)
	return work
end

local function ordered(): Workflow.Order
	local ask: { [string]: Workflow.Fields } = {}
	local seed: number?, metres: number? = nil, nil
	for field, value in values(5) do
		local step, number = string.match(field, "^([%w_-]+)%.([%w_]+)$")
		if step and number then
			ask[step] = ask[step] or {}
			ask[step][number] = value
		elseif field == "seed" and type(value) == "number" then
			seed = value
		elseif field == "metres" and type(value) == "number" then
			metres = value
		else
			error(`{field} is not seed, metres or <step>.<name>`, 0)
		end
	end
	return { id = words[3], words = words[4] or error(USAGE, 0), seed = seed, metres = metres, ask = ask }
end

local function decider(): Workflow.Decision
	return {
		step = "",
		action = "stop",
		actor = options.by or error("say who decides with --by NAME", 0),
		note = options.note,
		context = if options.independent then "independent" else "shared",
		blind = options.blind ~= nil,
	}
end

local function decide(folder: string, work: Workflow.Work, draft: Workflow.Decision): Workflow.Work
	local briefed = if draft.action == "approve" then briefOf(folder, work.workflow) else nil
	local brief = if briefed then briefed.brief else nil
	if brief then
		if brief.review.independence == "required" and draft.context ~= "independent" then
			error("the brief wants a reviewer who did not make it; if that is so, add --independent", 0)
		end
		if brief.review.blindness == "required" and not draft.blind then
			error("the brief wants a review made without knowing who made it; if that is so, add --blind", 0)
		end
	end
	local result, refused = Workflow.decide(configFor(folder), work, draft)
	if result == nil then error(refused, 0) end
	return result
end

local function decided(folder: string, work: Workflow.Work): Workflow.Work
	local action, draft = words[1], decider()
	draft.step = words[3] or ""
	if action == "stop" then
		draft.step = work.workflow.steps[1].id
	elseif action == "approve" or action == "drop" then
		draft.action = if action == "approve" then "approve" else "drop"
		draft.number = tonumber(words[4] or "")
	elseif action == "again" then
		draft.action = "again"
	elseif action == "change" then
		draft.action = "change"
		local ask: Workflow.Fields = {}
		for field, value in values(4) do
			local step, own = string.match(field, "^([%w_-]+)%.([%w_]+)$")
			if step and step ~= draft.step then error(`{field} is not a setting of {draft.step}`, 0) end
			ask[own or field] = value
		end
		draft.ask = ask
	else
		error(USAGE, 0)
	end
	return decide(folder, work, draft)
end

local function stored(folder: string): Workflow.Work
	local work, invalid = Workflow.decode(decoded(folder .. "/work.json"))
	return work or error(invalid, 0)
end

local function tidy(folder: string, work: Workflow.Work): Workflow.Work
	local apply, originals = options.yes ~= nil, options.originals ~= nil
	local result, removals, problem = Workflow.tidy(configFor(folder), work, { apply = apply, originals = originals })
	if result == nil then error(problem, 0) end
	Leftovers.removals(removals, if originals then {} else Workflow.items(result), apply)
	return result
end

local function batch(path: string): boolean
	shared = true
	local host: Batch.Host = {
		read = decoded,
		write = write,
		stored = stored,
		decide = decide,
		advance = function(folder: string, work: Workflow.Work, name: string): Workflow.Progress
			write(folder .. "/settings.txt", settingsPath)
			return advanced(folder, work, name)
		end,
		start = function(): () -> { string }
			local mark = string.sub(digest(`{path} {os.time()} {os.clock()} {math.random()}`), 1, 16)
			local stop: () -> { string }
			run, stop = Batch.runner(runOne, python, HERE, `{tostring(system.tmpdir())}/generate-{mark}`)
			return stop
		end,
		finish = writeReceipt,
		recall = function(ids: { string })
			for _, id in ids do
				local remembered = `{root}/{id}/settings.txt`
				if options.settings == nil and fs.exists(remembered) then
					settingsPath = read(remembered)
					return
				end
			end
		end,
		check = function(asked: Batch.Asked): Workflow.Work
			local work, refused = Workflow.open(workflowNamed(asked.workflow), asked.order)
			return work or error(refused, 0)
		end,
		hold = function(folder: string, action: () -> ())
			ensure(folder)
			if options.unlock and fs.exists(folder .. "/busy") then fs.remove(folder .. "/busy") end
			hold(folder, function()
				local remembered = folder .. "/settings.txt"
				if options.settings == nil and fs.exists(remembered) and read(remembered) ~= settingsPath then
					error(`it uses {read(remembered)}, and the others use {settingsPath}; say which with --settings`, 0)
				end
				action()
			end)
		end,
		begin = function(folder: string, asked: Batch.Asked): Workflow.Work
			return begin(folder, asked.workflow, asked.order)
		end,
		criteria = function(folder: string, work: Workflow.Work): string?
			local briefed = briefOf(folder, work.workflow)
			return if briefed then briefed.criteria else nil
		end,
	}
	local none: Workflow.Decision = { step = "", action = "stop", actor = "" }
	return Batch.run(host, root, path, options.answers, if options.answers then decider() else none)
end

local function main()
	parse()
	settingsPath, root, python = options.settings or settingsPath, options.made or root, options.python or python
	local action = words[1]
	if action == "list" and #words == 1 then return Leftovers.list(root, stored, os.time()) end
	if action == "batch" and #words == 2 then
		if not batch(words[2]) then process.exit(1) end
		return
	end
	if action == "arrivals" and #words <= 2 then
		local usual = settingsPath
		local function ask(folder: string): { Workflow.Original }
			local remembered = folder .. "/settings.txt"
			settingsPath = if options.settings == nil and fs.exists(remembered) then read(remembered) else usual
			return Workflow.arrivals(configFor(folder), stored(folder))
		end
		return Leftovers.arrivals(root, words[2], os.time(), ask)
	end
	local id = words[if action == "new" then 3 else 2]
	if action == nil or id == nil or string.find(id, "^%w[%w_-]*$") == nil then error(USAGE, 0) end
	local folder = `{root}/{id}`
	local remembered = folder .. "/settings.txt"
	if options.settings == nil and action ~= "new" and fs.exists(remembered) then settingsPath = read(remembered) end
	if action == "show" then return report(stored(folder)) end
	if action == "files" then return Leftovers.files(folder, stored(folder)) end
	if action == "tidy" and options.yes == nil then
		tidy(folder, stored(folder))
		return
	end
	if not fs.exists(folder) then
		if action ~= "new" then error(`there is no {id} in {root}`, 0) end
		ensure(folder)
	end
	hold(folder, function()
		local work = if action == "new" then begin(folder, words[2], ordered()) else stored(folder)
		write(remembered, settingsPath)
		if action == "adopt" then
			local adopted, unfit = Workflow.adopt(work, workflowNamed(work.workflow.name))
			if adopted == nil then error(unfit, 0) end
			briefOf(folder, adopted.workflow)
			work = adopted
			configFor(folder).save(work)
		elseif action == "tidy" then
			work = tidy(folder, work)
		elseif action ~= "new" and action ~= "run" then
			work = decided(folder, work)
		end
		goOn(folder, work)
	end)
end

local ran, problem = pcall(main)
if not ran then
	print(problem)
	process.exit(1)
end
