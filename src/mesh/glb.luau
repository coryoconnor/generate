--!strict

local Place = require "./place"
local object = require("../core/validation").object

export type Vector = { x: number, y: number, z: number }
export type Bounds = { min: Vector, max: Vector }
export type Primitive = { mesh: string, vertices: number, triangles: number, material: string?, bounds: Bounds }
export type Material = { name: string, color: { number }? }
export type Reading = {
	primitives: { Primitive },
	materials: { Material },
	triangles: number,
	vertices: number,
	bounds: Bounds,
}
export type Decode = (text: string) -> unknown
export type Result = { ok: true, reading: Reading } | { ok: false, reason: string }

local MAGIC = 0x46546C67
local JSON_CHUNK = 0x4E4F534A

type Object = { [string]: unknown }

local function record(value: unknown): Object return object(value) or {} end

local function list(value: unknown): { unknown }
	local out: { unknown } = {}
	if type(value) == "table" then
		for _, item in value do
			table.insert(out, item)
		end
	end
	return out
end

local function vector(value: unknown): Vector?
	local items = list(value)
	local x, y, z = items[1], items[2], items[3]
	if type(x) == "number" and type(y) == "number" and type(z) == "number" then return { x = x, y = y, z = z } end
	return nil
end

local function referenced(items: { unknown }, index: unknown): Object?
	return if type(index) == "number" then object(items[index + 1]) else nil
end

local function u32(bytes: string, at: number): number
	return buffer.readu32(buffer.fromstring(string.sub(bytes, at, at + 3)), 0)
end

type Part = { position: Object, indices: Object?, material: Material?, place: Place.Matrix }
type File = { document: Object, binaryStart: number, parts: { Part }, reading: Reading }

local function placed(place: Place.Matrix, min: Vector, max: Vector): Bounds
	local low: Vector = { x = math.huge, y = math.huge, z = math.huge }
	local high: Vector = { x = -math.huge, y = -math.huge, z = -math.huge }
	for corner = 0, 7 do
		local x, y, z = Place.apply(
			place,
			if corner % 2 == 0 then min.x else max.x,
			if corner // 2 % 2 == 0 then min.y else max.y,
			if corner // 4 == 0 then min.z else max.z
		)
		low = { x = math.min(low.x, x), y = math.min(low.y, y), z = math.min(low.z, z) }
		high = { x = math.max(high.x, x), y = math.max(high.y, y), z = math.max(high.z, z) }
	end
	return { min = low, max = high }
end

local function parse(bytes: string, decode: Decode): (File?, string)
	if #bytes < 20 or u32(bytes, 1) ~= MAGIC then return nil, "not a binary glTF file" end
	if u32(bytes, 5) ~= 2 then return nil, "only glTF version 2 is supported" end
	if u32(bytes, 9) ~= #bytes then return nil, "the declared length does not match the bytes" end
	local chunkLength = u32(bytes, 13)
	if u32(bytes, 17) ~= JSON_CHUNK or 20 + chunkLength > #bytes then
		return nil, "the first chunk is not the JSON chunk"
	end
	local ok, decoded = pcall(decode, string.sub(bytes, 21, 20 + chunkLength))
	local document = if ok then object(decoded) else nil
	if not document then return nil, "the JSON chunk does not decode to an object" end

	local accessors = list(document.accessors)
	local materials: { Material } = {}
	for index, raw in list(document.materials) do
		local entry = record(raw)
		local color = vector(record(entry.pbrMetallicRoughness).baseColorFactor)
		table.insert(materials, {
			name = if type(entry.name) == "string" then entry.name else `material{index}`,
			color = if color then { color.x, color.y, color.z } else nil,
		})
	end
	local parts: { Part } = {}
	local primitives: { Primitive } = {}
	local triangles, vertices = 0, 0
	local low: Vector = { x = math.huge, y = math.huge, z = math.huge }
	local high: Vector = { x = -math.huge, y = -math.huge, z = -math.huge }
	local meshes = list(document.meshes)
	local scene = referenced(list(document.scenes), document.scene or 0)
	local shown: { number }? = nil
	if scene and type(scene.nodes) == "table" then
		local indices: { number } = {}
		for _, index in list(scene.nodes) do
			if type(index) == "number" then table.insert(indices, index) end
		end
		shown = indices
	end
	local places = Place.placements(list(document.nodes), #meshes, shown)
	for meshIndex, rawMesh in meshes do
		local mesh = record(rawMesh)
		local name = if type(mesh.name) == "string" then mesh.name else `mesh{meshIndex}`
		for _, rawPrimitive in list(mesh.primitives) do
			local primitive = record(rawPrimitive)
			if primitive.mode ~= nil and primitive.mode ~= 4 then
				return nil, `{name} has a primitive that is not a triangle list`
			end
			local position = referenced(accessors, record(primitive.attributes).POSITION)
			if not position then return nil, `{name} has a primitive without positions` end
			local count, min, max = position.count, vector(position.min), vector(position.max)
			if type(count) ~= "number" or not min or not max then
				return nil, `{name} has positions without a count or bounds`
			end
			local corners: unknown = count
			local indices = referenced(accessors, primitive.indices)
			if type(primitive.indices) == "number" then corners = if indices then indices.count else nil end
			if type(corners) ~= "number" then return nil, `{name} has indices without a count` end
			if corners % 3 ~= 0 then return nil, `{name} has a corner count that is not a multiple of three` end
			local materialIndex = primitive.material
			local material = if type(materialIndex) == "number" then materials[materialIndex + 1] else nil
			for _, place in places[meshIndex] do
				local bounds = placed(place, min, max)
				table.insert(parts, { position = position, indices = indices, material = material, place = place })
				table.insert(primitives, {
					mesh = name,
					vertices = count,
					triangles = corners // 3,
					material = if material then material.name else nil,
					bounds = bounds,
				})
				triangles += corners // 3
				vertices += count
				local from, to = bounds.min, bounds.max
				low = { x = math.min(low.x, from.x), y = math.min(low.y, from.y), z = math.min(low.z, from.z) }
				high = { x = math.max(high.x, to.x), y = math.max(high.y, to.y), z = math.max(high.z, to.z) }
			end
		end
	end
	if #primitives == 0 then return nil, "the file has no mesh primitives" end
	local reading: Reading = {
		primitives = primitives,
		materials = materials,
		triangles = triangles,
		vertices = vertices,
		bounds = { min = low, max = high },
	}
	return { document = document, binaryStart = 21 + chunkLength, parts = parts, reading = reading }, ""
end

local function read(bytes: string, decode: Decode): Result
	local file, reason = parse(bytes, decode)
	return if file then { ok = true, reading = file.reading } else { ok = false, reason = reason }
end

export type Geometry = { material: string?, color: { number }?, positions: { number }, indices: { number } }
export type GeometryResult = { ok: true, primitives: { Geometry } } | { ok: false, reason: string }

local COMPONENT_SIZES: { [number]: number } = { [5121] = 1, [5123] = 2, [5125] = 4, [5126] = 4 }

local function numbers(bin: buffer, bufferViews: { unknown }, accessor: Object, expected: string): { number }?
	if accessor.type ~= expected then return nil end
	local count, componentType = accessor.count, accessor.componentType
	local view = referenced(bufferViews, accessor.bufferView)
	if not view or type(count) ~= "number" or type(componentType) ~= "number" then return nil end
	local size, width = COMPONENT_SIZES[componentType], if expected == "VEC3" then 3 else 1
	if not size then return nil end
	local viewOffset, accessorOffset, stride = view.byteOffset, accessor.byteOffset, view.byteStride
	local start = (if type(viewOffset) == "number" then viewOffset else 0)
		+ (if type(accessorOffset) == "number" then accessorOffset else 0)
	local step = if type(stride) == "number" and stride > 0 then stride else size * width
	if count > 0 and start + (count - 1) * step + width * size > buffer.len(bin) then return nil end
	local out: { number } = table.create(count * width, 0)
	if componentType == 5126 and width == 3 then
		for item = 0, count - 1 do
			local at = start + item * step
			local i = item * 3
			out[i + 1] = buffer.readf32(bin, at)
			out[i + 2] = buffer.readf32(bin, at + 4)
			out[i + 3] = buffer.readf32(bin, at + 8)
		end
		return out
	end
	local n = 0
	for item = 0, count - 1 do
		local base = start + item * step
		for component = 0, width - 1 do
			local at = base + component * size
			n += 1
			if componentType == 5126 then
				out[n] = buffer.readf32(bin, at)
			elseif componentType == 5123 then
				out[n] = buffer.readu16(bin, at)
			elseif componentType == 5125 then
				out[n] = buffer.readu32(bin, at)
			else
				out[n] = buffer.readu8(bin, at)
			end
		end
	end
	return out
end

local function geometry(bytes: string, decode: Decode): GeometryResult
	local file, invalid = parse(bytes, decode)
	if not file then return { ok = false, reason = invalid } end
	local start = file.binaryStart
	if start + 7 > #bytes then return { ok = false, reason = "the file has no binary chunk" } end
	local bin = buffer.fromstring(string.sub(bytes, start + 8, start + 7 + u32(bytes, start)))
	local bufferViews = list(file.document.bufferViews)
	local out: { Geometry } = {}
	for _, part in file.parts do
		local positions = numbers(bin, bufferViews, part.position, "VEC3")
		if not positions then return { ok = false, reason = "a primitive has positions that cannot be read" } end
		local indices = if part.indices
			then numbers(bin, bufferViews, part.indices, "SCALAR")
			else table.create(#positions // 3, 0)
		if not indices then return { ok = false, reason = "a primitive has indices that cannot be read" } end
		if not part.indices then
			for index = 1, #indices do
				indices[index] = index - 1
			end
		end
		if part.place ~= Place.IDENTITY then
			for index = 1, #positions, 3 do
				positions[index], positions[index + 1], positions[index + 2] =
					Place.apply(part.place, positions[index], positions[index + 1], positions[index + 2])
			end
			if Place.mirrored(part.place) then
				for index = 1, #indices, 3 do
					indices[index + 1], indices[index + 2] = indices[index + 2], indices[index + 1]
				end
			end
		end
		local material = part.material
		table.insert(out, {
			material = if material then material.name else nil,
			color = if material then material.color else nil,
			positions = positions,
			indices = indices,
		})
	end
	return { ok = true, primitives = out }
end

return table.freeze { read = read, geometry = geometry }
