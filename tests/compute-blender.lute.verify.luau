--!strict

local fs = require "@std/fs"
local json = require "@std/json"
local process = require "@std/process"
local Test = require "./harness"

local describe, it, expect = Test.describe, Test.it, Test.expect

local BLENDER = process.env.BLENDER
local FIXTURES = "tests/fixtures/compute"
local ROOT = "build/compute-blender-spec"

type Item = {
	name: string,
	faces: number,
	method: string?,
	backs: json.Value,
	missing: number?,
	reach: json.Value,
	low: string?,
}

local function blender(...: string)
	local command = { BLENDER or "", "-b", "--factory-startup", "--python-exit-code", "1", "-P" }
	for _, word in { FIXTURES .. "/shapes.py", "--", ROOT .. "/in", ... } do
		table.insert(command, word)
	end
	local result = process.run(command)
	assert(result.ok, result.stdout .. result.stderr)
end

local function finish(item: Item, ask: { [string]: string }?): (string, string)
	fs.writeStringToFile(
		ROOT .. "/in/request.json",
		json.serialize {
			items = {
				{
					name = item.name,
					full = item.name .. ".glb",
					metres = 1,
					pixels = 128,
					faces = item.faces,
					method = item.method,
					backs = item.backs,
					missing = item.missing,
					reach = item.reach,
					low = item.low,
				},
			},
		}
	)
	fs.writeStringToFile(
		ROOT .. "/settings.json",
		json.serialize {
			cap = {},
			services = { desktop = { blender = BLENDER or "" } },
			jobs = { finish = { service = "desktop", ask = ask } },
		}
	)
	local out = ("%s/out-%s"):format(ROOT, item.name)
	if fs.exists(out) then fs.removeDirectory(out, { recursive = true }) end
	local command = { "python", "-B", "compute/run.py", "finish", "--settings", ROOT .. "/settings.json" }
	table.insert(command, ("%s/in=%s"):format(ROOT, out))
	local result = process.run(command, { env = { PYTHONPATH = FIXTURES, PYTHONDONTWRITEBYTECODE = "1" } })
	local said, path = result.stdout .. result.stderr, ("%s/%s"):format(out, item.name)
	if not result.ok then return said, "" end
	blender("../out-" .. item.name .. "/" .. item.name .. ".glb")
	return said, fs.readFileToString(path .. ".json") .. fs.readFileToString(path .. ".measured.json")
end

local function number(facts: string, name: string): number
	local found = string.match(facts, `"{name}":%s*([-+%d.e]+)`)
	local value = if found then tonumber(found) else nil
	assert(value, `no {name} in {facts}`)
	return value
end

describe("finish", function()
	it("says what is wrong with a method before it starts Blender", function()
		fs.createDirectory(ROOT .. "/in", { makeParents = true })
		fs.writeStringToFile(ROOT .. "/in/crate.glb", "model")
		local function refused(item: Item, why: string) expect((finish(item))):toContain(why) end
		refused({ name = "crate", faces = 100, method = "shrink" }, "`method` is cut, wrap or wrap-seen")
		refused({ name = "crate", faces = 100, backs = 1.5 }, "`backs` is from 0 to 1")
		refused({ name = "crate", faces = 100, backs = true }, "`backs` is from 0 to 1")
		refused({ name = "crate", faces = 100, missing = 2 }, "`missing` is from 0 to 1")
		refused({ name = "crate", faces = 100, method = "wrap", reach = 0.1 }, "leave out `low` and `reach`")
		refused({ name = "crate", faces = 100, method = "wrap-seen", low = "crate.glb" }, "leave out `low` and `reach`")
	end)
end)

if BLENDER then
	describe("finish in a real Blender", function()
		it(
			"wraps a double-walled model in one skin that faces out, and keeps the inner wall out of its pictures",
			function()
				if fs.exists(ROOT) then fs.removeDirectory(ROOT, { recursive = true }) end
				fs.createDirectory(ROOT .. "/in", { makeParents = true })
				blender "make"
				local said, made = finish({ name = "shell", faces = 2000 }, { method = "wrap" })
				expect(said):toContain '"method": "wrap"'
				local count = number(made, "triangles")
				expect(count <= 2000 and count > 1800):toBe(true)
				for _, name in { "backs", "open", "hidden" } do
					expect(number(made, name)):toBe(0)
				end
				expect(number(made, "missing") < 0.01):toBe(true)
				local volume = number(made, "volume")
				expect(volume > 0.5 and volume < 0.53):toBe(true)
			end
		)

		it("leaves the underside out only when asked, and says so", function()
			local _, whole = finish { name = "cover", faces = 1000, method = "wrap" }
			local _, seen = finish { name = "cover", faces = 1000, method = "wrap-seen" }
			expect(string.find(whole, "left_out", 1, true)):toBe(nil)
			expect(seen):toContain '"left_out": "underside"'
			expect(number(whole, "volume") < 0.4 and number(seen, "volume") > 0.9):toBe(true)
			expect({ number(whole, "backs"), number(seen, "backs"), number(seen, "hidden") }):toEqual { 0, 0, 0 }
		end)

		it("keeps a thin part, or refuses to lose it unless that is accepted", function()
			local _, kept = finish { name = "antenna", faces = 2000, method = "wrap" }
			expect(number(kept, "missing") < 0.01):toBe(true)
			local said = finish { name = "antenna", faces = 2000, method = "wrap-seen" }
			expect(said):toContain "of the model's size is gone"
			local _, lost = finish { name = "antenna", faces = 2000, method = "wrap-seen", missing = 1 }
			expect(number(lost, "missing") > 0.7):toBe(true)
		end)

		it("refuses a count it cannot reach, and a surface that shows its back", function()
			local said = finish { name = "beads", faces = 40, method = "wrap" }
			expect(said):toContain "allow more than 40, or ask for `wrap-seen`, which leaves the underside out"
			expect((finish { name = "sheet", faces = 100 })):toContain "of what you see is the back of a face"
			local _, record = finish { name = "sheet", faces = 100, backs = 1, reach = json.null }
			expect(number(record, "backs") > 0.4):toBe(true)
		end)
	end)
end

return nil
