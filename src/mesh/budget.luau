--!strict

local Glb = require "./glb"
local Json = require "../core/ordered-json"

export type Budget = { triangles: number, size: { number }? }

local function extent(reading: Glb.Reading): { number }
	local low, high = reading.bounds.min, reading.bounds.max
	return { high.x - low.x, high.y - low.y, high.z - low.z }
end

local function exceeded(reading: Glb.Reading, budget: Budget): string?
	if reading.triangles > budget.triangles then
		return `the model has {reading.triangles} triangles, over the budget of {budget.triangles}`
	end
	local size = budget.size
	if size then
		for axis, wide in extent(reading) do
			if wide > size[axis] + 1e-4 then
				return `the model is {wide} wide on axis {axis}, over the size of {size[axis]}`
			end
		end
	end
	return nil
end

local function metadata(reading: Glb.Reading): { [string]: string }
	local wide = extent(reading)
	return {
		triangles = tostring(reading.triangles),
		vertices = tostring(reading.vertices),
		primitives = tostring(#reading.primitives),
		width = Json.number(wide[1]),
		height = Json.number(wide[2]),
		depth = Json.number(wide[3]),
	}
end

return { exceeded = exceeded, metadata = metadata }
