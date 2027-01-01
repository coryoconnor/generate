--!strict

local fs = require "@std/fs"
local process = require "@std/process"

local POLICY = "tools/bloat.policy"

local function run(...: string): string
	local result = process.run { ... }
	if not result.ok then
		print(result.stdout .. result.stderr)
		error(`take-upstream: "{table.concat({ ... }, " ")}" failed; nothing was pushed`, 0)
	end
	return (string.gsub(result.stdout, "%s+$", ""))
end

local function trees(text: string): string return assert(string.match(text, "trees = (%b{})"), POLICY .. ": no totals") end

local function withTrees(totals: string)
	local text = fs.readFileToString(POLICY)
	fs.writeStringToFile(POLICY, (string.gsub(text, "trees = %b{}", function() return "trees = " .. totals end)))
end

local function total(totals: string, name: string): number
	local plain = string.gsub(string.gsub(totals, '%["', ""), '"%]', "")
	for key, value in string.gmatch(plain, "([%w%.]+) = (%d+)") do
		if key == name then return assert(tonumber(value)) end
	end
	return 0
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
local base = trees(run("git", "show", run("git", "merge-base", "HEAD", "FETCH_HEAD") .. ":" .. POLICY))
local ours = trees(fs.readFileToString(POLICY))
if ours ~= base then
	withTrees(base)
	run("git", "commit", "-m", "Set aside this fork's size totals", "--", POLICY)
end
local merged = process.run { "git", "merge", "--no-edit", "FETCH_HEAD" }
if not merged.ok then
	print(merged.stdout .. merged.stderr)
	error(`take-upstream: settle the conflicts on {branch}, commit, then run lute run tools/gate.luau`, 0)
end
local theirs = trees(fs.readFileToString(POLICY))
local settled = ""
for before, name, close, value in string.gmatch(theirs, '([^%w%.]*)([%w%.]+)("?%]?) = (%d+)') do
	local key = name or ""
	settled ..= `{before}{name}{close} = {(tonumber(value) or 0) + total(ours, key) - total(base, key)}`
end
settled ..= " }"
if settled ~= theirs then
	withTrees(settled)
	run("git", "commit", "-m", "Add this fork's size totals to the new version's", "--", POLICY)
end
run("lute", "pkg", "install", "--vendor", "--locked")
local gate = process.run({ "lute", "run", "tools/gate.luau" }, { stdio = "inherit" })
print(`take-upstream: {branch} {if gate.ok then "passes" else "fails"} the gate; nothing was pushed`)
process.exit(if gate.ok then 0 else 1)
