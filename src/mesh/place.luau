--!strict

local Validation = require "../core/validation"

type Object = { [string]: unknown }
export type Matrix = { number }

local IDENTITY: Matrix = { 1, 0, 0, 0, 0, 1, 0, 0, 0, 0, 1, 0, 0, 0, 0, 1 }

local function numbers(value: unknown, otherwise: { number }): { number }
	local result: { number } = {}
	if type(value) == "table" then
		for _, item in value do
			if type(item) == "number" then table.insert(result, item) end
		end
	end
	return if #result == #otherwise then result else otherwise
end

local function multiply(left: Matrix, right: Matrix): Matrix
	local result: Matrix = {}
	for column = 0, 3 do
		for row = 1, 4 do
			local sum = 0
			for step = 0, 3 do
				sum += left[step * 4 + row] * right[column * 4 + step + 1]
			end
			result[column * 4 + row] = sum
		end
	end
	return result
end

local function own(node: Object): Matrix
	if node.matrix ~= nil then return numbers(node.matrix, IDENTITY) end
	local move, scale = numbers(node.translation, { 0, 0, 0 }), numbers(node.scale, { 1, 1, 1 })
	local turn = numbers(node.rotation, { 0, 0, 0, 1 })
	local x, y, z, w = turn[1], turn[2], turn[3], turn[4]
	local a, b, c = scale[1], scale[2], scale[3]
	return {
		(1 - 2 * (y * y + z * z)) * a,
		2 * (x * y + z * w) * a,
		2 * (x * z - y * w) * a,
		0,
		2 * (x * y - z * w) * b,
		(1 - 2 * (x * x + z * z)) * b,
		2 * (y * z + x * w) * b,
		0,
		2 * (x * z + y * w) * c,
		2 * (y * z - x * w) * c,
		(1 - 2 * (x * x + y * y)) * c,
		0,
		move[1],
		move[2],
		move[3],
		1,
	}
end

local function placements(nodes: { unknown }, meshes: number, shown: { number }?): { { Matrix } }
	local result: { { Matrix } } = {}
	for index = 1, meshes do
		result[index] = {}
	end
	local isChild: { [number]: boolean } = {}
	local children: { { number } } = {}
	for index, raw in nodes do
		children[index] = {}
		local node: Object = Validation.object(raw) or {}
		local listed = node.children
		if type(listed) ~= "table" then continue end
		for _, child in listed do
			if type(child) ~= "number" then continue end
			table.insert(children[index], child + 1)
			isChild[child + 1] = true
		end
	end
	local seen: { [number]: boolean } = {}
	local function visit(index: number, parent: Matrix)
		local node = Validation.object(nodes[index])
		if node == nil or seen[index] then return end
		seen[index] = true
		local world, mesh = multiply(parent, own(node)), node.mesh
		local places = if type(mesh) == "number" then result[mesh + 1] else nil
		if places then table.insert(places, if node.skin == nil then world else IDENTITY) end
		for _, child in children[index] do
			visit(child, world)
		end
	end
	if shown then
		for _, index in shown do
			visit(index + 1, IDENTITY)
		end
		return result
	end
	for index in nodes do
		if not isChild[index] then visit(index, IDENTITY) end
	end
	for _, places in result do
		if #places == 0 then table.insert(places, IDENTITY) end
	end
	return result
end

local function apply(matrix: Matrix, x: number, y: number, z: number): (number, number, number)
	return matrix[1] * x + matrix[5] * y + matrix[9] * z + matrix[13],
		matrix[2] * x + matrix[6] * y + matrix[10] * z + matrix[14],
		matrix[3] * x + matrix[7] * y + matrix[11] * z + matrix[15]
end

local function mirrored(m: Matrix): boolean
	return m[1] * (m[6] * m[11] - m[10] * m[7])
			- m[5] * (m[2] * m[11] - m[10] * m[3])
			+ m[9] * (m[2] * m[7] - m[6] * m[3])
		< 0
end

return { placements = placements, apply = apply, mirrored = mirrored, IDENTITY = IDENTITY }
