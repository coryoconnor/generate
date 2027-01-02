--!strict

local fs = require "@std/fs"
local json = require "@std/json"
local process = require "@std/process"
local OrderedJson = require "../src/core/ordered-json"
local Test = require "./harness"
local host = require "./fixtures/compute/host"

local describe, it, expect = Test.describe, Test.it, Test.expect
local FIXTURES = "tests/fixtures/compute"
local HOUSE = "tests/fixtures/mesh/house.glb"
local SIZE = { cores = 10, memory_gib = 0, minutes = 50, at_once = 8 }

type Fields = { [string]: unknown }
type Room = {
	root: string,
	write: (name: string, value: unknown) -> (),
	batch: (...string) -> (boolean, string),
	make: (...string) -> (boolean, string),
	log: () -> string,
}

local function step(id: string, more: Fields?): Fields
	local result: Fields =
		{ id = id, uses = "python", files = { "{name}.glb" }, ask = { script = FIXTURES .. "/worker.py" } }
	for field, value in more or {} do
		result[field] = value
	end
	return result
end

local function order(id: string, ask: Fields?, workflow: string?): Fields
	return { workflow = workflow or "prop", id = id, words = "a " .. id, ask = ask or {} }
end

local function room(name: string, service: Fields?, cap: number?, size: Fields?): Room
	local root = "build/batch-spec/" .. name
	local temporary = tostring(process.cwd()) .. "/build"
	if fs.exists(root) then fs.removeDirectory(root, { recursive = true }) end
	local real = host {}
	local function write(file: string, value: unknown) real.write(`{root}/{file}`, OrderedJson.value(value)) end
	local rival: Fields = { connector = "other", ledger = root .. "/ledger.jsonl", idle_seconds = 0 }
	for field, value in service or {} do
		rival[field] = value
	end
	local ask = { copies = HOUSE, log = root .. "/log.txt" }
	write("settings.json", {
		cap = { dollars_a_month = cap or 50 },
		services = { rival = rival },
		jobs = { python = { service = "rival", ask = ask, size = size or SIZE } },
		workflows = {
			prop = { steps = { step "one", step "two" } },
			single = { steps = { step("one", { ask = { script = FIXTURES .. "/worker.py", linger = 0.4 } }) } },
			judged = { steps = { step("one", { tries = 2, review = "director" }), step "two" } },
		},
	})
	local function make(...: string): (boolean, string)
		local arguments = { "lute", "run", "compute/make.luau", ... }
		table.insert(arguments, "--made")
		table.insert(arguments, root .. "/made")
		local ran = process.run(arguments, {
			env = {
				PYTHONPATH = FIXTURES,
				PYTHONDONTWRITEBYTECODE = "1",
				FAKE_WORKER = FIXTURES .. "/worker.py",
				MODAL_TOKEN_ID = "stand-in",
				TMP = temporary,
				TEMP = temporary,
				TMPDIR = temporary,
			},
		})
		return ran.ok, ran.stdout .. ran.stderr
	end
	return {
		root = root,
		write = write,
		log = function(): string
			return if fs.exists(root .. "/log.txt") then fs.readFileToString(root .. "/log.txt") else ""
		end,
		make = make,
		batch = function(...: string): (boolean, string) return make("batch", root .. "/orders.json", ...) end,
	}
end

local function count(text: string, word: string): number return select(2, string.gsub(text, word, "")) end

describe("many orders at once", function()
	it("moves each order on by itself, keeps the others when one fails, and pays once", function()
		local at = room "alone"
		local settings = { "--settings", at.root .. "/settings.json" }
		at.write("orders.json", {
			orders = {
				order("slow", { one = { ["until"] = at.root .. "/fast-is-done" } }),
				order("fast", { two = { leaves = at.root .. "/fast-is-done" } }),
				order("broken", { two = { needs = at.root .. "/part" } }),
			},
		})
		local ok, said = at.batch(table.unpack(settings))
		expect(ok):toBe(false)
		expect(said):toContain "slow: done"
		expect(said):toContain "fast: done"
		expect(said):toContain "broken: failed"
		expect(said):toContain "part is not there"
		expect(said):toContain "2 done, 1 failed"
		expect(count(at.log(), "start")):toBe(6)
		at.write("part", "here")
		ok, said = at.batch()
		expect(said):toContain "3 done"
		expect(ok):toBe(true)
		expect(count(at.log(), "start")):toBe(7)
		ok, said = at.batch()
		expect(said):toContain "3 done"
		expect(said):toContain "$0.00 for what was made"
		expect(count(at.log(), "start")):toBe(7)
	end)

	it("gathers what waits for a person, and takes the answers together and only once", function()
		local at = room "judged"
		at.write(
			"orders.json",
			{ orders = { order("hut", nil, "judged"), order("mill", nil, "judged"), order "barn" } }
		)
		local ok, said = at.batch("--settings", at.root .. "/settings.json")
		expect(ok):toBe(true)
		expect(said):toContain "2 to look at, one waits for director:"
		expect(said):toContain "barn: done"
		local file = at.root .. "/made/orders.batch.json"
		local report = fs.readFileToString(file)
		expect(count(report, '"number": 2')):toBe(2)
		expect(count(report, '"action"')):toBe(0)
		report = string.gsub(report, '"id": "hut"', '"id": "hut", "action": "approve", "number": 2')
		report = string.gsub(report, '"id": "mill"', '"id": "mill", "action": "again"')
		host({}).write(at.root .. "/answers.json", report)
		local answers = { "--answers", at.root .. "/answers.json" }
		ok, said = at.batch(table.unpack(answers))
		expect(said):toContain "--by NAME"
		host({}).write(file, report)
		ok, said = at.batch()
		expect(said):toContain "has answers in it"
		table.insert(answers, "--by")
		table.insert(answers, "director")
		ok, said = at.batch(table.unpack(answers))
		expect(ok):toBe(true)
		expect(said):toContain "hut: done"
		expect(said):toContain "1 to look at, one waits for director:"
		local made = count(at.log(), "start")
		ok, said = at.batch(table.unpack(answers))
		expect(ok):toBe(true)
		expect(said):toContain "mill: it has moved on since that answer"
		expect(count(at.log(), "start")):toBe(made)
	end)

	it("refuses a list with a mistake before anything starts, and an order that became another", function()
		local at = room "mistakes"
		local settings = { "--settings", at.root .. "/settings.json" }
		local function refused(second: Fields, why: string)
			at.write("orders.json", { orders = { order "hut", second } })
			local ok, said = at.batch(table.unpack(settings))
			expect(ok):toBe(false)
			expect(said):toContain(why)
			expect(at.log()):toBe ""
		end
		refused(order "Hut", "Hut is there twice")
		refused(order("mill", { three = {} }), "has no step three")
		refused(order("mill", nil, "castle"), "no workflow castle")
		refused({ workflow = "prop", id = "mill", words = "a mill", sede = 1 }, "unknown field sede")
		at.write("orders.json", { orders = { order "hut" } })
		expect((at.batch(table.unpack(settings)))):toBe(true)
		at.write("orders.json", { orders = { order("hut", { one = { new = 1 } }), order "mill" } })
		local ok, said = at.batch(table.unpack(settings))
		expect(ok):toBe(false)
		expect(said):toContain "hut: failed"
		expect(said):toContain "begun from another order"
		expect(said):toContain "mill: done"
		local moved = fs.readFileToString(at.root .. "/settings.json")
		host({}).write(at.root .. "/other.json", moved)
		at.batch("--settings", at.root .. "/other.json")
		expect(fs.readFileToString(at.root .. "/made/hut/settings.txt")):toContain "/settings.json"
		expect(fs.readFileToString(at.root .. "/made/mill/settings.txt")):toContain "/other.json"
		at.write("orders.json", { orders = { order "new", order "mill" } })
		ok, said = at.batch()
		expect(said):toContain "2 done"
	end)

	it("leaves an order that something else works on, and takes it over only when told", function()
		local at = room "held"
		at.write("orders.json", { orders = { order "hut", order "mill" } })
		host({}).write(at.root .. "/made/hut/busy", "yesterday")
		local settings = { "--settings", at.root .. "/settings.json" }
		local ok, said = at.batch(table.unpack(settings))
		expect(ok):toBe(false)
		expect(said):toContain "worked on since yesterday"
		expect(said):toContain "mill: done"
		table.insert(settings, "--unlock")
		expect((at.batch(table.unpack(settings)))):toBe(true)
		expect(fs.exists(at.root .. "/made/hut/busy")):toBe(false)
	end)
end)

describe("one shared service", function()
	local function most(log: string): number
		local now, top = 0, 0
		for word in string.gmatch(log, "(%w+) [^\n]+\n") do
			now += if word == "start" then 1 else -1
			top = math.max(top, now)
		end
		return top
	end
	local function six(at: Room): { orders: { Fields } }
		local orders: { Fields } = {}
		for index = 1, 6 do
			orders[index] = order("prop" .. index, nil, "single")
		end
		return { orders = orders }
	end

	it("never runs more jobs than the service or the kind may", function()
		local limits: { [string]: number } = { service = 8, kind = 2 }
		for name, kind in limits do
			local size = table.clone(SIZE)
			size.at_once = kind
			local at = room("most-" .. name, { at_once = if kind == 2 then 8 else 2 }, nil, size)
			at.write("orders.json", six(at))
			local _, said = at.batch("--settings", at.root .. "/settings.json")
			expect(said):toContain "6 done"
			expect(count(at.log(), "end")):toBe(6)
			expect(most(at.log()) <= 2):toBe(true)
		end
	end)

	it("opens a rented setup once for all the orders that use it", function()
		local opens = "build/batch-spec/opens/opens.txt"
		local at = room("opens", { opens = opens })
		at.write("orders.json", six(at))
		local _, said = at.batch("--settings", at.root .. "/settings.json")
		expect(said):toContain "6 done"
		expect(count(fs.readFileToString(opens), "open")):toBe(1)
	end)

	it("sends a batch through the Modal connector", function()
		local at = room("modal", { connector = "modal", volume = "models" })
		at.write("orders.json", { orders = { order "hut" } })
		local _, said = at.batch("--settings", at.root .. "/settings.json")
		expect(said):toContain "1 done"
	end)

	it("waits for held money to come back, and refuses only what cannot fit", function()
		local at = room("cap", nil, 1.5)
		at.write("orders.json", six(at))
		local settings = { "--settings", at.root .. "/settings.json" }
		local _, said = at.batch(table.unpack(settings))
		expect(said):toContain "6 done"
		local month = process.run {
			"python",
			"-c",
			"import datetime as d; print(d.datetime.now(d.timezone.utc).strftime('%Y-%m'), end='')",
		}
		local left =
			`\{"id": "lost", "month": "{month.stdout}", "kind": "python", "service": "rival", "dollars": 1, "held": true}\n`
		at = room("lost", nil, 1.5)
		host({}).write(at.root .. "/ledger.jsonl", left)
		at.write("orders.json", { orders = { order "hut" } })
		_, said = at.batch("--settings", at.root .. "/settings.json")
		expect(said):toContain "refused: python could cost $1.00"
		expect(at.log()):toBe ""
	end)

	local function program(file: string, name: string, ...: string): string
		local root = "build/batch-spec/" .. name
		if fs.exists(root) then fs.removeDirectory(root, { recursive = true }) end
		local ran = process.run { "python", "-B", `{FIXTURES}/{file}.py`, root .. "/ledger.jsonl", ... }
		expect(ran.stderr):toBe ""
		return ran.stdout
	end

	local function writers(name: string, mode: string): string return program("writers", name, "24", mode) end
	local function runners(name: string): string return program("runners", name, name) end

	it(
		"gives back what a job that was cut off could not have spent",
		function()
			expect(writers("cut", "cut")):toBe "refused while it runs, $0.17 after it is gone, then there is room"
		end
	)

	it(
		"counts held money beside a bill that is above the ledger",
		function() expect(writers("billed", "billed")):toBe "1 held beside the bill" end
	)

	it("clears a lock that a crash left, and stops a job that waits when told", function()
		expect(writers("abandoned", "abandoned")):toBe "went on"
		expect(writers("stopped", "stopped")):toBe "stopped before it started"
		expect(runners "opening"):toBe "two closed, stopped before it started, one closed, "
	end)

	it(
		"closes a session that opens while the runner is interrupted",
		function() expect(runners "late"):toBe "1 closed" end
	)

	it("closes every session though one fails, and says once why jobs wait for the bill", function()
		local closing = runners "closing"
		expect(closing):toContain "session three could not be closed and may still cost money (no network)"
		expect(closing):toContain "two closed, one closed"
		local told = runners "told"
		expect(count(told, "\n")):toBe(1)
		expect(told):toContain "waiting: the bill cannot be read, so new jobs try again for up to an hour: request 0 failed"
	end)

	it("names a rented session that could not be closed, and how to look, after the report", function()
		local at = room("sticks", { sticks = true })
		at.write("orders.json", { orders = { order("hut", nil, "single") } })
		local ok, said = at.batch("--settings", at.root .. "/settings.json")
		expect(ok):toBe(true)
		local done = assert(string.find(said, "1 done", 1, true), said)
		local told = string.find(
			said,
			"look at this: the rented session for python on rival, which the rival page shows",
			1,
			true
		)
		assert(told and told > done, said)
		ok, said = at.make("new", "single", "den", "a den", "--settings", at.root .. "/settings.json")
		expect(ok):toBe(true)
		expect(said):toContain "look at this: the rented session for python on rival"
		ok, said = at.make("new", "single", "bad", "a bad", "one.fail=true", "--settings", at.root .. "/settings.json")
		expect(ok):toBe(false)
		expect(said):toContain "the job failed"
		expect(said):toContain "look at this: the rented session for python on rival"
	end)

	it("says at once that the service is busy, before the job that waits is made", function()
		local at = room("busy", { full = "build/batch-spec/busy/full", at_once = 1 })
		host({}).write(at.root .. "/full", "1")
		at.write("orders.json", { orders = { order("hut", nil, "single") } })
		local _, said = at.batch("--settings", at.root .. "/settings.json")
		local told = assert(string.find(said, "the service is busy", 1, true), said)
		assert(told < assert(string.find(said, "made in", 1, true), said), "it was said too late")
		expect(said):toContain "1 done"
	end)

	it("goes on after the computer sleeps or the bill cannot be read for a moment", function()
		expect(runners "woken"):toBe "1 job after a sleep, then over, True"
		expect(writers("offline", "offline")):toContain "held"
		expect(writers("freed", "freed")):toBe "at once"
	end)

	it("gives the place back after a bad answer, and ends when the runner dies", function()
		local at = room("odd", { at_once = 1, first = "build/batch-spec/odd/first" })
		local settings = { "--settings", at.root .. "/settings.json" }
		host({}).write(at.root .. "/first", "stray")
		at.write("orders.json", six(at))
		local _, said = at.batch(table.unpack(settings))
		expect(said):toContain "outside the output folder"
		expect(said):toContain "5 done, 1 failed"
		host({}).write(at.root .. "/first", "die")
		_, said = at.batch(table.unpack(settings))
		expect(said):toContain "the program that runs the jobs stopped"
		_, said = at.batch(table.unpack(settings))
		expect(said):toContain "6 done"
	end)

	it("takes one job at a time on this computer unless the settings say more", function()
		local at = room(
			"desktop",
			{ connector = "desktop", python = { python = "python" }, turn = { "python", FIXTURES .. "/worker.py" } }
		)
		at.write("orders.json", six(at))
		local _, said = at.batch("--settings", at.root .. "/settings.json")
		expect(said):toContain "6 done"
		expect(most(at.log())):toBe(1)
	end)

	it(
		"loses nothing when many processes write the ledger together",
		function() expect(writers("writers", "5")):toBe "120 jobs, 120 settled, $12.00, never over 7, 0 marks" end
	)

	it("waits through the service's own refusals when it has a shared limit", function()
		local root = "build/batch-spec/full"
		if fs.exists(root) then fs.removeDirectory(root, { recursive = true }) end
		local real = host {}
		real.write(root .. "/in/draw.py", "")
		real.write(root .. "/in/request.json", '{"items": [{"name": "a", "script": "draw.py"}]}')
		local function refusals(modal: Fields): process.ProcessResult
			real.write(root .. "/full", "9")
			modal.volume, modal.ledger = "models", root .. "/ledger.jsonl"
			real.write(
				root .. "/settings.json",
				OrderedJson.value {
					cap = { dollars_a_month = 50 },
					services = { modal = modal },
					jobs = { python = { service = "modal", size = SIZE } },
				}
			)
			local pair = `{root}/in={root}/out`
			return process.run({
				"python",
				"-B",
				"compute/run.py",
				"python",
				"--settings",
				root .. "/settings.json",
				pair,
			}, {
				env = { PYTHONPATH = FIXTURES, FAKE_WORKER = FIXTURES .. "/worker.py", FAKE_FULL = root .. "/full" },
			})
		end
		expect(refusals({}).stderr):toContain "no more computers"
		local waited = refusals { at_once = 4 }
		expect(waited.stderr):toBe ""
		expect(fs.readFileToString(root .. "/full")):toBe "0"
		expect(count(waited.stdout, "trying again")):toBe(1)
	end)
end)

return nil
