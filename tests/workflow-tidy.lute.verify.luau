--!strict

local json = require "@std/json"
local Generate = require "../src/core"
local Test = require "./harness"
local Workflow = require "../src/workflow"
local sha256 = require "./fixtures/sha256"
local studio = require "./fixtures/studio"

local describe, it, expect = Test.describe, Test.it, Test.expect
type Studio = typeof(studio())
local LOOK = { apply = false, originals = false }
local APPLY = { apply = true, originals = false }
local ALL = { apply = true, originals = true }
local STEPS = {
	steps = {
		{ id = "paint", uses = "draw", tries = 3, review = "director", keep = { "vault" } },
		{ id = "shape", uses = "model", keep = { "vault" } },
		{ id = "finish", uses = "model", keep = { "vault" } },
	},
}

local PLAIN = {
	steps = { { id = "paint", uses = "draw", tries = 3, review = "director" }, { id = "shape", uses = "model" } },
}

local function decide(at: Studio, work: Workflow.Work, decision: Workflow.Decision): Workflow.Work
	local result, refused = Workflow.decide(at.config, work, decision)
	return assert(result, refused)
end

local function pick(at: Studio, given: Workflow.Work, number: number): Workflow.Work
	local work = decide(at, given, { step = "paint", action = "approve", number = number, actor = "director" })
	local progress = Workflow.advance(at.config, work)
	assert(progress.state == "done", progress.state)
	return progress.work
end

local function begin(at: Studio): Workflow.Work
	local workflow = assert(Workflow.read("prop", STEPS))
	local work = assert(Workflow.open(workflow, { id = "crate", words = "a crate", seed = 7 }))
	return Workflow.advance(at.config, work).work
end

local function standings(work: Workflow.Work): { string }
	local result: { string } = {}
	for _, item in Workflow.items(work) do
		table.insert(result, `{item.made.step} {item.made.number} {item.standing}`)
	end
	return result
end

local function count(files: { [string]: string }, pattern: string): number
	local total = 0
	for name in files do
		total += if string.find(name, pattern) then 1 else 0
	end
	return total
end

local function tidy(at: Studio, work: Workflow.Work, options: typeof(LOOK)): (Workflow.Work, { Workflow.Removal })
	local result, removals, problem = Workflow.tidy(at.config, work, options)
	return assert(result, problem), removals
end

describe("leftovers", function()
	it("says what each file is for, and refuses to tidy work that is still going", function()
		local at = studio()
		local open = begin(at)
		expect(standings(open)):toEqual { "paint 1 waiting", "paint 2 waiting", "paint 3 waiting" }
		local result, removals, problem = Workflow.tidy(at.config, open, ALL)
		expect(result):toBe(nil)
		expect(#removals):toBe(0)
		assert(string.find(problem, "still going", 1, true), problem)
		local work = decide(at, open, { step = "paint", action = "drop", number = 3, actor = "director" })
		work = pick(at, pick(at, work, 2), 1)
		expect(standings(work)):toEqual {
			"paint 1 used",
			"paint 2 spare",
			"paint 3 dropped",
			"shape 1 replaced",
			"shape 2 used",
			"finish 1 replaced",
			"finish 2 used",
		}
		local stopped = decide(at, open, { step = "paint", action = "stop", actor = "director" })
		expect(standings(stopped)):toEqual { "paint 1 abandoned", "paint 2 abandoned", "paint 3 abandoned" }
	end)

	it("lists first, then removes what is not used, and keeps the result and every original", function()
		local at = studio()
		local work = pick(at, pick(at, begin(at), 2), 1)
		local files, vault = count(at.files, "."), count(at.vault, ".")
		local same, listed = tidy(at, work, LOOK)
		expect(same):toBe(work)
		expect(count(at.files, ".")):toBe(files)
		local after, removed = tidy(at, work, APPLY)
		expect(removed):toEqual(listed)
		expect(count(at.files, ".")):toBe(1)
		assert(at.files["made/finish-2.txt"], "the finished result was removed")
		expect(count(at.vault, ".")):toBe(vault)
		local again = assert(Workflow.decode(json.deserialize(Workflow.encode(after))))
		local _, nothing = tidy(at, again, APPLY)
		expect(#nothing):toBe(0)
		table.clear(at.calls)
		expect(Workflow.advance(at.config, again).state):toBe "done"
		expect(at.calls):toEqual {}
	end)

	it("removes unused originals only when asked, and never one that the result still uses", function()
		local at = studio()
		local work = pick(at, pick(at, begin(at), 2), 1)
		local after = tidy(at, work, ALL)
		expect(count(at.vault, "paint%-1")):toBe(1)
		expect(count(at.vault, "paint%-2")):toBe(0)
		expect(count(at.vault, "shape%-1")):toBe(0)
		expect(count(at.vault, "shape%-2")):toBe(1)
		expect(standings(after)[2]):toBe "paint 2 removed"
		local refused =
			Workflow.decide(at.config, after, { step = "paint", action = "approve", number = 2, actor = "director" })
		expect(refused):toBe(nil)
		table.clear(at.calls)
		expect(Workflow.advance(at.config, pick(at, after, 1)).state):toBe "done"
		expect(at.calls):toEqual {}
	end)

	it("leaves a copy whose original is missing or damaged, and a file that someone changed", function()
		for _, damage in { "gone", "bent" } do
			local at = studio()
			local work = pick(at, begin(at), 1)
			for name in at.vault do
				if string.find(name, "shape", 1, true) then at.vault[name] = if damage == "bent" then "x" else nil end
			end
			at.files["made/paint-2.txt"] = "painted over by hand"
			local _, listed = tidy(at, work, LOOK)
			local after, removals = tidy(at, work, APPLY)
			expect(removals):toEqual(listed)
			assert(at.files["made/shape-1.txt"], "the only good copy was removed")
			expect(at.files["made/paint-2.txt"]):toBe "painted over by hand"
			expect(at.files["made/paint-3.txt"]):toBe(nil)
			expect(standings(after)[2]):toBe "paint 2 spare"
		end
	end)

	it("keeps a file that two versions share while one of them is used", function()
		local at = studio()
		local draw = assert(at.config.makers.draw)
		at.config.makers.draw = {
			run = function(call: Workflow.Call): Workflow.Reply
				local reply = draw.run(call)
				assert(reply.ok, "the maker failed")
				at.files["made/paint.txt"] = "the same"
				for _, files in reply.made do
					local artifact = files[1].artifact
					artifact.locator, artifact.digest = "made/paint.txt", sha256 "the same"
					files[1].derivation = Generate.derivation {
						artifactId = artifact.id,
						artifactDigest = artifact.digest,
						origin = "original",
						parents = {},
						invocation = files[1].derivation.invocation,
					}
				end
				return reply
			end,
		}
		local first = pick(at, begin(at), 1)
		local stored = count(at.vault, "paint%-")
		tidy(at, pick(at, first, 2), ALL)
		expect(stored):toBe(1)
		expect(count(at.vault, "paint%-")):toBe(1)
		local plain = assert(Workflow.read("prop", PLAIN))
		local open = assert(Workflow.open(plain, { id = "box", words = "a box", seed = 7 }))
		tidy(at, pick(at, Workflow.advance(at.config, open).work, 1), APPLY)
		assert(at.files["made/paint.txt"], "the picture in use was removed")
	end)

	it("does not count a place that the settings no longer name", function()
		local at = studio()
		local work = pick(at, begin(at), 1)
		local store = assert(at.config.store)
		store.places = {}
		work = assert(Workflow.adopt(work, assert(Workflow.read("prop", PLAIN))))
		work = decide(at, work, { step = "paint", action = "drop", number = 3, actor = "director" })
		expect(Workflow.advance(at.config, work).state):toBe "done"
		tidy(at, work, APPLY)
		assert(
			at.files["made/shape-1.txt"] and at.files["made/paint-1.txt"],
			"a file with no known original was removed"
		)
		expect(at.files["made/paint-2.txt"]):toBe(nil)
	end)

	it("clears everything of stopped work, and keeps its history", function()
		local at = studio()
		local work = decide(at, pick(at, begin(at), 1), { step = "paint", action = "stop", actor = "director" })
		work = Workflow.advance(at.config, work).work
		local after = tidy(at, work, ALL)
		expect(count(at.files, ".")):toBe(0)
		expect(count(at.vault, "history")):toBe(1)
		expect(count(at.vault, ".")):toBe(1)
		expect(count(at.vault, "history")):toBe(1)
		Workflow.advance(at.config, after)
		expect(count(at.vault, "history")):toBe(1)
	end)

	it("makes again what was removed when a later change needs it", function()
		local at = studio()
		local work = pick(at, begin(at), 1)
		local thin: Workflow.Decision = { step = "finish", action = "change", ask = { faces = 1 }, actor = "director" }
		local full: Workflow.Decision = { step = "finish", action = "change", ask = { faces = 2 }, actor = "director" }
		work = Workflow.advance(at.config, decide(at, work, thin)).work
		work = Workflow.advance(at.config, decide(at, work, full)).work
		work = tidy(at, work, ALL)
		table.clear(at.calls)
		local back = Workflow.advance(at.config, decide(at, work, thin))
		expect(back.state):toBe "done"
		expect(at.calls):toEqual { "finish x1" }
	end)
end)

return nil
