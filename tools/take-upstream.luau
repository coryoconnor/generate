--!strict

local process = require "@std/process"

local function run(...: string): string
	local result = process.run { ... }
	if not result.ok then
		print(result.stdout .. result.stderr)
		error(`take-upstream: "{table.concat({ ... }, " ")}" failed; nothing was pushed`, 0)
	end
	return (string.gsub(result.stdout, "%s+$", ""))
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
local merged = process.run { "git", "merge", "--no-edit", "FETCH_HEAD" }
if not merged.ok then
	print(merged.stdout .. merged.stderr)
	error(`take-upstream: settle the conflicts on {branch}, commit, then run lute run tools/gate.luau`, 0)
end
run("lute", "pkg", "install", "--vendor", "--locked")
local gate = process.run({ "lute", "run", "tools/gate.luau" }, { stdio = "inherit" })
print(`take-upstream: {branch} {if gate.ok then "passes" else "fails"} the gate; nothing was pushed`)
process.exit(if gate.ok then 0 else 1)
