--!strict

local fs = require "@std/fs"
local json = require "@std/json"
local process = require "@std/process"
local Compute = require "../../../src/compute"
local sha256 = require "../sha256"

return function(environment: { [string]: string }): Compute.Host
	return {
		run = function(arguments: { string }): Compute.Ran
			local ran = process.run(arguments, { env = environment })
			return { ok = ran.ok, stdout = ran.stdout, stderr = ran.stderr }
		end,
		write = function(path: string, bytes: string)
			local folder = assert(string.match(path, "^(.*)/"), path)
			if not fs.exists(folder) then fs.createDirectory(folder, { makeParents = true }) end
			fs.writeStringToFile(path, bytes)
		end,
		read = function(path: string): string return fs.readFileToString(path) end,
		digest = sha256,
		decode = json.deserialize,
	}
end
