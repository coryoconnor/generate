--!strict

local fs = require "@std/fs"
local process = require "@std/process"

local POLICY = "tools/bloat.policy"
local LIMITS = { "trees = %b{}", 'match = "CHANGELOG.md", lines = %d+' }

local function run(...: string): string
	local result = process.run { ... }
	if not result.ok then
		print(result.stdout .. result.stderr)
		error(`take-upstream: "{table.concat({ ... }, " ")}" failed; nothing was pushed`, 0)
	end
	return (string.gsub(result.stdout, "%s+$", ""))
end

local function limits(text: string, pattern: string): string
	return assert(string.match(text, pattern), `{POLICY}: no {pattern}`)
end

local function amount(text: string, name: string): number
	local plain = string.gsub(string.gsub(text, '%["', ""), '"%]', "")
	for key, value in string.gmatch(plain, "([%w%.]+) = (%d+)") do
		if key == name then return tonumber(value) or 0 end
	end
	return 0
end

local function settle(theirs: string, ours: string, base: string): string
	local settled, from = "", 1
	while true do
		local first, last, name, close, value = string.find(theirs, '([%w%.]+)("?%]?) = (%d+)', from)
		if first == nil or last == nil then return settled .. string.sub(theirs, from) end
		local key = tostring(name)
		local sum = (tonumber(value) or 0) + amount(ours, key) - amount(base, key)
		settled ..= `{string.sub(theirs, from, first - 1)}{key}{close} = {sum}`
		from = last + 1
	end
end

local function rewrite(message: string, path: string, change: (string) -> string)
	local text = fs.readFileToString(path)
	local changed = change(text)
	if changed == text then return end
	fs.writeStringToFile(path, changed)
	run("git", "commit", "-m", message, "--", path)
end

local function swap(text: string, pattern: string, with: string): string
	return (string.gsub(text, pattern, function() return with end))
end

local remote = process.args[2] or "upstream"
assert(run("git", "status", "--porcelain") == "", "take-upstream: commit or set aside your changes first")
run("git", "fetch", "--no-tags", remote, "main")
local version = run("git", "rev-parse", "--short", "FETCH_HEAD")
if run("git", "rev-list", "--count", "HEAD..FETCH_HEAD") == "0" then
	print(`take-upstream: already has {version}`)
	return
end
local branch = `take-upstream-{version}`
run("git", "switch", "-c", branch)
local base = run("git", "show", run("git", "merge-base", "HEAD", "FETCH_HEAD") .. ":" .. POLICY)
local ours = fs.readFileToString(POLICY)
rewrite("Set aside this fork's size limits", POLICY, function(text)
	for _, pattern in LIMITS do
		text = swap(text, pattern, limits(base, pattern))
	end
	return text
end)
local merged = process.run { "git", "merge", "--no-edit", "FETCH_HEAD" }
if not merged.ok then
	print(merged.stdout .. merged.stderr)
	error(`take-upstream: settle the conflicts on {branch}, commit, then run lute run tools/gate.luau`, 0)
end
rewrite("Add this fork's size limits to the new version's", POLICY, function(text)
	for _, pattern in LIMITS do
		text = swap(text, pattern, settle(limits(text, pattern), limits(ours, pattern), limits(base, pattern)))
	end
	return text
end)
rewrite(
	"Part the changelog's entries",
	"CHANGELOG.md",
	function(text) return (string.gsub(text, "([^\n])\n## ", "%1\n\n## ")) end
)
run("lute", "pkg", "install", "--vendor", "--locked")
local gate = process.run({ "lute", "run", "tools/gate.luau" }, { stdio = "inherit" })
print(`take-upstream: {branch} {if gate.ok then "passes" else "fails"} the gate; nothing was pushed`)
process.exit(if gate.ok then 0 else 1)
