--!strict

local fs = require "@std/fs"
local process = require "@std/process"
local Test = require "./harness"

local describe, it, expect = Test.describe, Test.it, Test.expect
local TOOL = fs.readFileToString "tools/take-upstream.luau"
local GATE = 'local fs = require "@std/fs"\nif fs.exists "broken.txt" then error("broken", 0) end\n'

local function write(path: string, text: string)
	local folder = assert(string.match(path, "^(.*)/"), path)
	if not fs.exists(folder) then fs.createDirectory(folder, { makeParents = true }) end
	fs.writeStringToFile(path, text)
end

local function policy(changelog: number, all: number, docs: number): string
	return `return \{\n\tfiles = \{ \{ match = "CHANGELOG.md", lines = {changelog} } },\n`
		.. `\ttrees = \{ ["."] = {all}, docs = {docs} },\n}\n`
end

local function git(folder: string, ...: string): string
	local ran = process.run({ "git", ... }, { cwd = folder })
	assert(ran.ok, ran.stdout .. ran.stderr)
	return (string.gsub(ran.stdout, "%s+$", ""))
end

local function commit(folder: string, files: { [string]: string })
	for path, text in files do
		write(`{folder}/{path}`, text)
	end
	git(folder, "add", "-A")
	git(folder, "commit", "-m", "change")
end

local function pair(name: string): (string, string)
	local root = "build/take-upstream-spec/" .. name
	if fs.exists(root) then fs.removeDirectory(root, { recursive = true }) end
	local theirs, ours = root .. "/theirs", root .. "/ours"
	fs.createDirectory(theirs, { makeParents = true })
	git(theirs, "init", "-b", "main")
	local function identify(folder: string)
		local settings: { [string]: string } =
			{ ["user.name"] = "test", ["user.email"] = "test@example.com", ["commit.gpgsign"] = "false" }
		for key, value in settings do
			git(folder, "config", key, value)
		end
		git(folder, "config", "core.autocrlf", "false")
	end
	identify(theirs)
	commit(theirs, {
		["tools/take-upstream.luau"] = TOOL,
		["tools/gate.luau"] = GATE,
		["tools/bloat.policy"] = policy(10, 100, 50),
		["CHANGELOG.md"] = "# Changelog\n",
		["pkg.luau"] = 'return { package = { name = "test/test", version = "0.0.1", dependencies = {} } }\n',
		[".gitignore"] = ".lpm/\n.lute/\n",
		["words.txt"] = "first\n",
	})
	git(root, "clone", "theirs", "ours")
	identify(ours)
	git(ours, "remote", "rename", "origin", "upstream")
	local locked = process.run({ "lute", "pkg", "install", "--vendor" }, { cwd = ours })
	assert(locked.ok, locked.stdout .. locked.stderr)
	commit(ours, { ["tools/bloat.policy"] = policy(13, 140, 60) })
	return theirs, ours
end

local function take(folder: string): { ok: boolean, said: string }
	local ran = process.run({ "lute", "run", "tools/take-upstream.luau" }, { cwd = folder })
	return { ok = ran.ok, said = ran.stdout .. ran.stderr }
end

describe("take-upstream", function()
	it("merges on its own branch, adds both sets of limits, and pushes nothing", function()
		local theirs, ours = pair "merge"
		local start = git(ours, "rev-parse", "main")
		commit(theirs, { ["tools/bloat.policy"] = policy(11, 105, 51), ["new.txt"] = "new\n" })
		local upstream = git(theirs, "for-each-ref")
		local taken = take(ours)
		assert(taken.ok, taken.said)
		expect(taken.said):toContain "passes the gate; nothing was pushed"
		expect(git(ours, "branch", "--show-current")):toContain "take-upstream-"
		expect(git(ours, "rev-parse", "main")):toBe(start)
		expect(fs.readFileToString(ours .. "/tools/bloat.policy")):toBe(policy(14, 145, 61))
		expect(fs.exists(ours .. "/new.txt")):toBe(true)
		expect(git(ours, "status", "--porcelain")):toBe ""
		expect(git(theirs, "for-each-ref")):toBe(upstream)
		local again = take(ours)
		assert(again.ok, again.said)
		expect(again.said):toContain "already has"
	end)

	it("stops at a conflict or unsaved work, and says when the gate fails", function()
		local theirs, ours = pair "refuse"
		write(ours .. "/words.txt", "unsaved\n")
		local unsaved = take(ours)
		expect(unsaved.ok):toBe(false)
		expect(unsaved.said):toContain "set aside your changes first"
		expect(git(ours, "branch", "--show-current")):toBe "main"
		git(ours, "checkout", "--", "words.txt")
		commit(theirs, { ["broken.txt"] = "broken\n" })
		local broken = take(ours)
		expect(broken.ok):toBe(false)
		expect(broken.said):toContain "fails the gate; nothing was pushed"
		git(ours, "switch", "main")
		commit(ours, { ["words.txt"] = "ours\n" })
		commit(theirs, { ["words.txt"] = "theirs\n" })
		local upstream = git(theirs, "for-each-ref")
		local conflict = take(ours)
		expect(conflict.ok):toBe(false)
		expect(conflict.said):toContain "settle the conflicts on take-upstream-"
		expect(git(theirs, "for-each-ref")):toBe(upstream)
	end)
end)

return nil
