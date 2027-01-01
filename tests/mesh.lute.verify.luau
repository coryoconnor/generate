--!strict
local Mesh = require "../src/mesh"
local Test = require "./harness"
local fs = require "@std/fs"
local json = require "@std/json"
local describe, it, expect = Test.describe, Test.it, Test.expect

local HOUSE = fs.readFileToString "tests/fixtures/mesh/house.glb"

describe("binary glTF meshes", function()
	it("measures triangles, vertices, materials and bounds", function()
		local result = Mesh.glb.read(HOUSE, json.deserialize)
		assert(result.ok, "the fixture did not read")
		local reading = result.reading
		expect({ reading.triangles, reading.vertices }):toEqual { 40, 72 }
		expect({ #reading.primitives, #reading.materials }):toEqual { 2, 2 }
		expect(reading.bounds.min.x):toBe(-2)
		expect(math.abs(reading.bounds.max.y - 3.5) < 1e-4):toBe(true)
	end)

	it("refuses bytes that are not a version 2 binary glTF", function()
		expect(Mesh.glb.read("not a mesh at all", json.deserialize).ok):toBe(false)
		expect(Mesh.glb.read(string.sub(HOUSE, 1, 40), json.deserialize).ok):toBe(false)
	end)

	it("decodes geometry and emits runtime mesh data with colours, positions and indices", function()
		local result = Mesh.glb.geometry(HOUSE, json.deserialize)
		assert(result.ok, "the fixture geometry did not decode")
		local wall = result.primitives[1]
		expect({ #wall.positions, #wall.indices }):toEqual { 72, 36 }
		expect(wall.color):toEqual { 0.8799999952316284, 0.8399999737739563, 0.75 }
		local source = Mesh.data.emit(result.primitives)
		expect(source):toContain "color = { 0.88, 0.84, 0.75 },"
		expect(string.sub(source, 1, 9)):toBe "--!strict"
		expect(Mesh.data.emit(result.primitives)):toBe(source)
	end)
end)

describe("placed parts", function()
	it("measures and reads each part where its node puts it", function()
		local length = buffer.readu32(buffer.fromstring(HOUSE), 12)
		local text = string.sub(HOUSE, 21, 20 + length)
		local function with(pattern: string, added: string): string
			local changed = string.gsub(text, pattern, function(found: string): string return added .. found end, 1)
			assert(changed ~= text, "the fixture has changed")
			local padded = changed .. string.rep(" ", -#changed % 4)
			local head = buffer.create(20)
			buffer.copy(head, 0, buffer.fromstring(HOUSE), 0, 20)
			buffer.writeu32(head, 8, #HOUSE + #padded - length)
			buffer.writeu32(head, 12, #padded)
			return buffer.tostring(head) .. padded .. string.sub(HOUSE, 21 + length)
		end
		local plain = Mesh.glb.geometry(HOUSE, json.deserialize)
		local bytes = with('"name"%s*:%s*"Post"', '"translation":[0,10,0],"scale":[-1,1,1],')
		local read, shape = Mesh.glb.read(bytes, json.deserialize), Mesh.glb.geometry(bytes, json.deserialize)
		assert(read.ok and shape.ok and plain.ok, "the moved model did not read")
		expect(math.abs(read.reading.bounds.max.y - 13) < 1e-4):toBe(true)
		local before, after = plain.primitives[2], shape.primitives[2]
		expect(after.positions[1]):toBe(-before.positions[1])
		expect(after.positions[2]):toBe(before.positions[2] + 10)
		expect({ after.indices[2], after.indices[3] }):toEqual { before.indices[3], before.indices[2] }
		local hidden = string.gsub(text, '("nodes"%s*:%s*%[%s*0)%s*,%s*1(%s*%])', "%1%2", 1)
		assert(hidden ~= text, "the fixture scene has changed")
		local one = string.sub(HOUSE, 1, 20)
			.. hidden
			.. string.rep(" ", length - #hidden)
			.. string.sub(HOUSE, 21 + length)
		local shown = Mesh.glb.read(one, json.deserialize)
		assert(shown.ok, "the scene did not read")
		expect(#shown.reading.primitives):toBe(1)
	end)
end)

return nil
