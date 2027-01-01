--!strict

local json = require "@std/json"
local Generate = require "../src/core"
local Store = require "../src/store"
local Test = require "./harness"
local Workflow = require "../src/workflow"
local sha256 = require "./fixtures/sha256"

local describe, it, expect = Test.describe, Test.it, Test.expect
local PAINT = { id = "paint", uses = "draw", tries = 3, review = "director" }
local DIRECTED = {
	steps = {
		PAINT,
		{ id = "shape", uses = "model", keep = { "vault" } },
		{ id = "finish", uses = "model", ask = { faces = 8000 } },
		{ id = "look", uses = "picture", judges = "finish", review = "director" },
	},
}
local QUICK = { steps = { { id = "paint", uses = "draw" }, { id = "shape", uses = "model" } } }

type Studio = {
	config: Workflow.Config,
	files: { [string]: string },
	vault: { [string]: string },
	calls: { string },
	saved: { Workflow.Work },
	reply: { [string]: Workflow.Reply },
}

local function studio(): Studio
	local files: { [string]: string }, vault: { [string]: string } = {}, {}
	local calls: { string }, saved: { Workflow.Work } = {}, {}
	local reply: { [string]: Workflow.Reply } = {}
	local clock = 0
	local function maker(call: Workflow.Call): Workflow.Reply
		local planned = reply[call.step.id]
		if planned then return planned end
		table.insert(calls, `{call.step.id} x{#call.options}`)
		local parents: { Generate.ParentRef }, read = {}, ""
		for _, input in call.inputs do
			table.insert(parents, { artifactId = input.artifact.id, artifactDigest = input.artifact.digest })
			read ..= input.bytes
		end
		local made: { { Workflow.File } } = {}
		for index, option in call.options do
			local bytes = `{call.words}|{Generate.canonical(call.ask)}|{option.seed}|{read}`
			local id, locator =
				`{call.id}.{call.step.id}.{option.number}`, `{call.folder}/{call.step.id}-{option.number}.txt`
			files[locator] = bytes
			local artifact: Generate.Artifact = {
				id = id,
				digest = sha256(bytes),
				digestAlgorithm = "sha256",
				mediaType = "text/plain",
				locator = locator,
				metadata = {},
			}
			local derivation = Generate.derivation {
				artifactId = id,
				artifactDigest = artifact.digest,
				origin = if #parents > 0 then "derived" else "original",
				parents = parents,
				invocation = {
					tool = "any-tool",
					toolVersion = "1",
					parametersFingerprint = Generate.fingerprint(call.ask),
					deterministic = true,
				},
			}
			made[index] = { { artifact = artifact, derivation = derivation } }
		end
		return { ok = true, made = made, seconds = 2, costMicros = 30000 * #call.options }
	end
	local config: Workflow.Config = {
		folder = "made",
		makers = {
			draw = { run = maker },
			model = { run = maker, fields = { faces = true, prompt = true } },
			picture = { run = maker },
		},
		store = {
			digest = sha256,
			places = {
				vault = {
					put = function(name: string, bytes: string) vault[name] = bytes end,
					get = function(name: string): string? return vault[name] end,
				},
			},
		},
		read = function(path: string): string return files[path] or error(path .. " is missing", 0) end,
		write = function(path: string, bytes: string) files[path] = bytes end,
		digest = sha256,
		now = function(): number
			clock += 1
			return clock
		end,
		save = function(work: Workflow.Work) table.insert(saved, work) end,
	}
	return { config = config, files = files, vault = vault, calls = calls, saved = saved, reply = reply }
end

local function brief(): Generate.Brief
	return Generate.brief {
		id = "crate.v1",
		kind = "rigid-mesh",
		intent = { role = "a crate" },
		review = { rubric = "prop", rubricFingerprint = "prop-v1", views = { "front" } },
		provenance = { requireParentLineage = true },
		delivery = { semanticId = "crate", target = "local" },
	}
end

local BRIEF = Generate.briefFingerprint(brief())

local function start(value: unknown, order: Workflow.Order?): Workflow.Work
	local workflow, invalid = Workflow.read("prop", value)
	assert(workflow, invalid)
	local work, refused =
		Workflow.open(workflow, order or { id = "crate", words = "a crate", seed = 7, briefFingerprint = BRIEF })
	return assert(work, refused)
end

local function decide(at: Studio, work: Workflow.Work, decision: Workflow.Decision): Workflow.Work
	local result, refused = Workflow.decide(at.config, work, decision)
	return assert(result, refused)
end

local function approve(at: Studio, work: Workflow.Work, step: string, number: number): Workflow.Work
	return decide(
		at,
		work,
		{ step = step, action = "approve", number = number, actor = "director", context = "independent", blind = true }
	)
end

local function expectWaiting(progress: Workflow.Progress, step: string, who: string)
	assert(progress.state == "waiting", progress.state)
	expect(progress.step):toBe(step)
	expect(progress.who):toBe(who)
end

local function expectFailed(progress: Workflow.Progress, step: string, reason: string)
	assert(progress.state == "failed", progress.state)
	expect(progress.step):toBe(step)
	assert(string.find(progress.reason, reason, 1, true), progress.reason)
end

local RUN: { host: string, environment: { [string]: string }, role: string? } =
	{ host = "test", environment = { computer = "test" } }

describe("workflow", function()
	it("goes straight through when nothing asks for a review", function()
		local at = studio()
		local progress = Workflow.advance(at.config, start(QUICK))
		expect(progress.state):toBe "done"
		expect(at.calls):toEqual { "paint x1", "shape x1" }
		local receipt = Workflow.receipt(progress.work, brief(), RUN)
		expect(receipt.status):toBe "produced"
		local liked = Workflow.receipt(approve(at, progress.work, "shape", 1), brief(), RUN)
		expect(liked.status):toBe "accepted"
		expect(Generate.manifest(liked, { "crate.shape.1" }).entries[1].semanticId):toBe "crate"
	end)

	it("pauses for the person named, and goes on from the one they pick", function()
		local at = studio()
		local first = Workflow.advance(at.config, start(DIRECTED))
		expectWaiting(first, "paint", "director")
		expect(at.calls):toEqual { "paint x3" }
		local second = Workflow.advance(at.config, approve(at, first.work, "paint", 2))
		expectWaiting(second, "look", "director")
		expect(at.calls):toEqual { "paint x3", "shape x1", "finish x1", "look x1" }
		local views = Workflow.views(second.work)
		local parent = assert(views[2].chosen).files[1].derivation.parents[1]
		expect(parent.artifactId):toBe "crate.paint.2"
		local done = Workflow.advance(at.config, approve(at, second.work, "look", 1))
		expect(done.state):toBe "done"
		local receipt = Workflow.receipt(done.work, brief(), RUN)
		expect(receipt.status):toBe "accepted"
		expect(receipt.costMicros):toBe(6 * 30000)
		expect(Generate.manifest(receipt, { "crate.finish.1" }).entries[1].reviewId):toBe "crate/look/1/review"
	end)

	it("makes again only what a change touches, and never pays twice for the same thing", function()
		local at = studio()
		local work = Workflow.advance(at.config, start(DIRECTED)).work
		work = Workflow.advance(at.config, approve(at, work, "paint", 1)).work
		table.clear(at.calls)
		work = decide(at, work, { step = "finish", action = "change", ask = { faces = 5000 }, actor = "director" })
		local thinner = Workflow.advance(at.config, work)
		expectWaiting(thinner, "look", "director")
		expect(at.calls):toEqual { "finish x1", "look x1" }
		table.clear(at.calls)
		local other = Workflow.advance(at.config, approve(at, thinner.work, "paint", 3))
		expectWaiting(other, "look", "director")
		expect(at.calls):toEqual { "shape x1", "finish x1", "look x1" }
		table.clear(at.calls)
		local back = Workflow.advance(at.config, approve(at, other.work, "paint", 1))
		expectWaiting(back, "look", "director")
		expect(at.calls):toEqual {}
	end)

	it("tries again with new seeds, and can still go back to an earlier one after a change", function()
		local at = studio()
		local work = Workflow.advance(at.config, start(DIRECTED)).work
		work =
			Workflow.advance(at.config, decide(at, work, { step = "paint", action = "again", actor = "helper" })).work
		local change: Workflow.Decision =
			{ step = "paint", action = "change", ask = { words = "a dark crate" }, actor = "helper", note = "too pale" }
		work = Workflow.advance(at.config, decide(at, work, change)).work
		local seeds: { number } = {}
		for _, made in Workflow.views(work)[1].candidates do
			table.insert(seeds, made.seed)
		end
		expect(seeds):toEqual { 7, 8, 9, 10, 11, 12, 7, 8, 9 }
		assert(string.find(at.files["made/paint-7.txt"], "a dark crate", 1, true), "the new words were not used")
		local picked = Workflow.advance(at.config, approve(at, work, "paint", 2))
		expectWaiting(picked, "look", "director")
	end)

	it("lets an approval lapse when what it judged is made anew", function()
		local at = studio()
		local work = Workflow.advance(at.config, start(DIRECTED)).work
		work = Workflow.advance(at.config, approve(at, work, "paint", 1)).work
		work = Workflow.advance(at.config, approve(at, work, "look", 1)).work
		local again =
			Workflow.advance(at.config, decide(at, work, { step = "finish", action = "again", actor = "director" }))
		expectWaiting(again, "look", "director")
	end)

	it("reads its own saved file back, and refuses one that was changed", function()
		local at = studio()
		local work = Workflow.advance(at.config, start(DIRECTED)).work
		work = Workflow.advance(at.config, approve(at, work, "paint", 2)).work
		local text = Workflow.encode(work)
		local again = assert(Workflow.decode(json.deserialize(text)))
		expect(Workflow.encode(again)):toBe(text)
		expectWaiting(Workflow.advance(at.config, again), "look", "director")
		expect(#at.calls):toBe(4)
		local bent = string.gsub(text, '"tool": "any%-tool"', '"tool": "other"', 1)
		local refused, reason = Workflow.decode(json.deserialize(bent))
		expect(refused):toBe(nil)
		assert(string.find(reason, "was changed", 1, true), reason)
		local forged = string.gsub(text, '"actor": "director"', '"actor": "helper"', 1)
		expect(Workflow.decode(json.deserialize(forged))):toBe(nil)
	end)

	it("keeps the chosen original, fetches it back when lost, and goes on after a failed keep", function()
		local at = studio()
		local work = Workflow.advance(at.config, start(DIRECTED)).work
		work = approve(at, work, "paint", 1)
		local store = at.config.store
		at.config.store = nil
		local failed = Workflow.advance(at.config, work)
		expectFailed(failed, "shape", "no store")
		expect(#at.calls):toBe(1)
		at.config.store = store
		local kept = Workflow.advance(at.config, failed.work)
		expectWaiting(kept, "look", "director")
		expect(at.calls):toEqual { "paint x3", "shape x1", "finish x1", "look x1" }
		local original = at.files["made/shape-1.txt"]
		expect(at.vault[`prop/crate/shape-1-{string.sub(sha256(original), 1, 12)}.txt`]):toBe(original)
		at.files["made/shape-1.txt"] = nil
		local change: Workflow.Decision =
			{ step = "finish", action = "change", ask = { faces = 3000 }, actor = "director" }
		expectWaiting(Workflow.advance(at.config, decide(at, kept.work, change)), "look", "director")
		expect(at.files["made/shape-1.txt"]):toBe(original)
		at.files["made/paint-1.txt"] = "something else"
		local redo = decide(at, kept.work, { step = "shape", action = "again", actor = "director" })
		expectFailed(Workflow.advance(at.config, redo), "shape", "changed after it was made")
	end)

	it("saves each result at once, so a later failure costs nothing twice", function()
		local at = studio()
		at.reply.shape = { ok = false, waiting = false, reason = "out of memory" }
		expectFailed(Workflow.advance(at.config, start(QUICK)), "shape", "out of memory")
		at.reply = {}
		local resumed = at.saved[#at.saved]
		expect(#resumed.events):toBe(1)
		at.config.makers.draw = { run = function(): Workflow.Reply return error("it ran again", 0) end }
		at.config.makers.model = {
			run = function(): Workflow.Reply return { ok = false, waiting = true, reason = "a person makes this" } end,
		}
		expectWaiting(Workflow.advance(at.config, resumed), "shape", "maker")
		at.config.makers.model =
			{ run = function(): Workflow.Reply return { ok = true, made = {}, seconds = 0, costMicros = 0 } end }
		expectFailed(Workflow.advance(at.config, resumed), "shape", "it made 0 of the 1")
		at.config.makers = {}
		expectFailed(Workflow.advance(at.config, resumed), "paint", "nothing here can draw")
	end)

	it("refuses a decision that nobody could mean", function()
		local at = studio()
		local work = Workflow.advance(at.config, start(DIRECTED)).work
		local dropped = decide(at, work, { step = "paint", action = "drop", number = 1, actor = "helper" })
		local cases: { { work: Workflow.Work, decision: Workflow.Decision, says: string } } = {
			{
				work = work,
				decision = { step = "paint", action = "approve", number = 1, actor = "helper" },
				says = "waits for director",
			},
			{
				work = work,
				decision = { step = "paint", action = "approve", number = 9, actor = "director" },
				says = "no current number 9",
			},
			{
				work = dropped,
				decision = { step = "paint", action = "drop", number = 1, actor = "director" },
				says = "no current number 1",
			},
			{
				work = work,
				decision = { step = "shape", action = "again", actor = "director" },
				says = "has not been reached",
			},
			{
				work = work,
				decision = { step = "finish", action = "change", ask = { face = 5000 }, actor = "director" },
				says = "no setting face",
			},
			{
				work = work,
				decision = { step = "paint", action = "change", ask = { words = 1984 }, actor = "director" },
				says = "words is not text",
			},
			{
				work = work,
				decision = { step = "paint", action = "change", actor = "director" },
				says = "what to change",
			},
			{
				work = work,
				decision = { step = "carve", action = "again", actor = "director" },
				says = "no step carve",
			},
			{ work = work, decision = { step = "paint", action = "again", actor = "" }, says = "who decided" },
		}
		for _, case in cases do
			local result, reason = Workflow.decide(at.config, case.work, case.decision)
			expect(result):toBe(nil)
			assert(string.find(reason, case.says, 1, true), reason)
		end
		local stopped =
			Workflow.advance(at.config, decide(at, work, { step = "paint", action = "stop", actor = "director" }))
		expect(stopped.state):toBe "stopped"
		expect(#at.calls):toBe(1)
	end)

	it("holds the next step until the one before it is judged", function()
		local at = studio()
		local work = start {
			steps = {
				{ id = "paint", uses = "draw" },
				{ id = "look", uses = "picture", judges = "paint", review = "director" },
				{ id = "shape", uses = "model" },
			},
		}
		local first = Workflow.advance(at.config, work)
		expectWaiting(first, "look", "director")
		expect(at.calls):toEqual { "paint x1", "look x1" }
		expect(Workflow.advance(at.config, approve(at, first.work, "look", 1)).state):toBe "done"
	end)

	it("approves only the bytes that were looked at", function()
		local at = studio()
		local work = Workflow.advance(at.config, start(DIRECTED)).work
		work = Workflow.advance(at.config, approve(at, work, "paint", 1)).work
		local model = at.files["made/finish-1.txt"]
		at.files["made/finish-1.txt"] = "sculpted over"
		local decision: Workflow.Decision = { step = "look", action = "approve", number = 1, actor = "director" }
		local refused, reason = Workflow.decide(at.config, work, decision)
		expect(refused):toBe(nil)
		assert(string.find(reason, "changed after it was made", 1, true), reason)
		at.files["made/finish-1.txt"] = model
		local done = Workflow.advance(at.config, approve(at, work, "look", 1)).work
		local other = brief()
		other.review.rubric.id = "another"
		expect(pcall(Workflow.receipt, done, other, RUN)):toBe(false)
	end)

	it("keeps the good versions when one is unusable, and asks what to do when none is left", function()
		local at = studio()
		local draw = at.config.makers.draw.run
		at.config.makers.draw = {
			run = function(call: Workflow.Call): Workflow.Reply
				local reply = draw(call)
				if reply.ok then
					reply.problems = { [1] = "broken" }
					reply.made[1] = {}
				end
				return reply
			end,
		}
		local some = Workflow.advance(at.config, start(DIRECTED))
		expectWaiting(some, "paint", "director")
		expect(#Workflow.views(some.work)[1].candidates):toBe(2)
		assert(Workflow.decode(json.deserialize(Workflow.encode(some.work))))
		local none = Workflow.advance(at.config, start(QUICK))
		expectFailed(none, "paint", "broken; use again or change on paint")
		local seen = #at.calls
		expectFailed(Workflow.advance(at.config, none.work), "paint", "broken")
		expect(#at.calls):toBe(seen)
		at.config.makers.draw = { run = draw }
		local again = decide(at, none.work, { step = "paint", action = "again", actor = "me" })
		local done = Workflow.advance(at.config, again)
		expect(done.state):toBe "done"
		expect(assert(Workflow.views(done.work)[1].chosen).seed):toBe(8)
	end)

	it("lets only the approver set aside what they approved, and take it back", function()
		local at = studio()
		local work = Workflow.advance(at.config, start(DIRECTED)).work
		work = approve(at, work, "paint", 1)
		local drop: Workflow.Decision = { step = "paint", action = "drop", number = 1, actor = "helper" }
		expect(Workflow.decide(at.config, work, drop)):toBe(nil)
		drop.actor = "director"
		work = decide(at, work, drop)
		expectWaiting(Workflow.advance(at.config, work), "paint", "director")
		expectWaiting(Workflow.advance(at.config, approve(at, work, "paint", 1)), "look", "director")
	end)

	it("takes corrected steps for work that is open, and keeps what was made", function()
		local at = studio()
		local work = Workflow.advance(at.config, start(DIRECTED)).work
		local longer = assert(Workflow.read("prop", { steps = { PAINT, { id = "shape", uses = "model" } } }))
		local adopted = assert(Workflow.adopt(work, longer))
		expect(Workflow.advance(at.config, approve(at, adopted, "paint", 1)).state):toBe "done"
		expect(at.calls):toEqual { "paint x3", "shape x1" }
	end)

	it("does not make again because a number was saved", function()
		local at = studio()
		local order: Workflow.Order = { id = "crate", words = "a crate", ask = { paint = { tint = 1 / 3 } } }
		local work = Workflow.advance(at.config, start(QUICK, order)).work
		local again = assert(Workflow.decode(json.deserialize(Workflow.encode(work))))
		expect(Workflow.advance(at.config, again).state):toBe "done"
		expect(#at.calls):toBe(2)
	end)

	it("refuses a workflow that would skip a review by a slip", function()
		local cases: { { steps: { { [string]: unknown } }, says: string } } = {
			{ steps = { { id = "a", uses = "draw", reveiw = "director" } }, says = "unknown field reveiw" },
			{ steps = { { id = "a", uses = "draw", tries = 4 } }, says = "needs a review" },
			{ steps = { { id = "a", uses = "draw" }, { id = "a", uses = "draw" } }, says = "two steps named a" },
			{ steps = { { id = "a", uses = "draw", from = { "b" } } }, says = "not an earlier step" },
			{
				steps = { { id = "a", uses = "draw" }, { id = "b", uses = "draw", judges = "a" } },
				says = "needs a review",
			},
			{ steps = { { id = "a", uses = "draw" }, { id = "A", uses = "draw" } }, says = "two steps named A" },
			{
				steps = { { id = "a", uses = "draw" }, { id = "b", uses = "draw", from = { "a", "a" } } },
				says = "twice",
			},
			{ steps = {}, says = "no steps" },
		}
		for _, case in cases do
			local workflow, reason = Workflow.read("prop", { steps = case.steps })
			expect(workflow):toBe(nil)
			assert(string.find(reason, case.says, 1, true), reason)
		end
		local workflow = assert(Workflow.read("prop", QUICK))
		local work, reason = Workflow.open(workflow, { id = "x", words = "x", ask = { finsh = { faces = 1 } } })
		expect(work):toBe(nil)
		assert(string.find(reason, "no step finsh", 1, true), reason)
	end)
end)

return nil
