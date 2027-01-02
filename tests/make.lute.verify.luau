--!strict

local fs = require "@std/fs"
local json = require "@std/json"
local process = require "@std/process"
local Compute = require "../src/compute"
local Files = require "../compute/files"
local GoogleDrive = require "../src/store/google-drive"
local OrderedJson = require "../src/core/ordered-json"
local Store = require "../src/store"
local Test = require "./harness"
local Workflow = require "../src/workflow"
local host = require "./fixtures/compute/host"
local sha256 = require "./fixtures/sha256"

local describe, it, expect = Test.describe, Test.it, Test.expect
local FIXTURES = "tests/fixtures/compute"
local FAIL = "build/make-spec/refuse-to-run"
local HOUSE = "tests/fixtures/mesh/house.glb"

describe("store", function()
	it("keeps one file in every place, never over another, and reads round a damaged copy", function()
		local one: { [string]: string }, two: { [string]: string } = {}, {}
		local function place(files: { [string]: string }): Store.Place
			return {
				put = function(name: string, bytes: string) files[name] = bytes end,
				get = function(name: string): string? return files[name] end,
				remove = function(name: string) files[name] = nil end,
			}
		end
		local store: Store.Store = { digest = sha256, places = { one = place(one), two = place(two) } }
		local kept = Store.keep(store, "bytes", "prop/crate/shape-1", "glb", { "one", "two" })
		assert(kept.ok, "it was not kept")
		one[kept.name] = "damaged"
		local fetched = Store.fetch(store, kept.name, kept.digest, { "one", "two" })
		assert(fetched.ok and fetched.place == "two" and fetched.bytes == "bytes", "the good copy was not used")
		local over = Store.keep(store, "bytes", "prop/crate/shape-1", "glb", { "one" })
		assert(not over.ok and string.find(over.reason, "other bytes", 1, true), "a damaged copy was accepted")
		expect(one[kept.name]):toBe "damaged"
		expect(Store.remove(store, kept.name, kept.digest, "one") ~= nil):toBe(true)
		expect(one[kept.name]):toBe "damaged"
		expect(Store.remove(store, kept.name, kept.digest, "two")):toBe(nil)
		expect(two[kept.name]):toBe(nil)
		expect(Store.remove(store, "../settings.json", kept.digest, "one") ~= nil):toBe(true)
		expect(Store.keep(store, "bytes", "prop/crate/shape-1", "glb", { "three" }).ok):toBe(false)
		expect(Store.keep(store, "bytes", "prop/crate/shape-1", "glb", {}).ok):toBe(false)
		expect(Store.fetch(store, "../settings.json", kept.digest, { "one" }).ok):toBe(false)
	end)

	it("reads a file to its end, whatever size a synced folder reports", function()
		local text = string.rep("0123456789", 20000)
		for _, reported in { 0, 7, #text - 1, #text, #text + 50 } do
			local read = Files.whole(reported, function(bytes: buffer, at: number, room: number): number
				local count = math.min(room, 65536, #text - at)
				buffer.writestring(bytes, at, string.sub(text, at + 1, at + count))
				return count
			end)
			expect(read == text):toBe(true)
		end
		Files.write("build/make-spec/whole.bin", text)
		expect(Files.read "build/make-spec/whole.bin" == text):toBe(true)
	end)

	it("says when a folder is missing or full, and leaves no half file under the real name", function()
		local files: { [string]: string } = {}
		local there, room = false, 100
		local place = Store.folder("drive", {
			exists = function(path: string): boolean return if path == "drive" then there else files[path] ~= nil end,
			read = function(path: string): string return files[path] end,
			write = function(path: string, bytes: string) files[path] = string.sub(bytes, 1, room) end,
			move = function(from: string, to: string)
				files[to], files[from] = files[from], nil
			end,
			remove = function(path: string) files[path] = nil end,
		})
		local store: Store.Store = { digest = sha256, places = { drive = place } }
		local function keep(): Store.Kept return Store.keep(store, "a master", "crate", "glb", { "drive" }) end
		local gone = keep()
		assert(not gone.ok and string.find(gone.reason, "drive is not there", 1, true), "a missing drive was accepted")
		expect(next(files)):toBe(nil)
		there, room = true, 3
		local full = keep()
		assert(not full.ok and string.find(full.reason, "is it full", 1, true), "a cut-off file was accepted")
		expect(next(files)):toBe(nil)
		room = 100
		local kept = keep()
		assert(kept.ok, if kept.ok then "" else kept.reason)
		expect(files["drive/" .. kept.name]):toBe "a master"
	end)

	it("says before it writes that a place has too little room", function()
		local files: { [string]: string } = {}
		local room: number? = 7
		local place = Store.folder("drive", {
			exists = function(path: string): boolean return path == "drive" or files[path] ~= nil end,
			read = function(path: string): string return files[path] end,
			write = function(path: string, bytes: string) files[path] = bytes end,
			move = function(from: string, to: string)
				files[to], files[from] = files[from], nil
			end,
			remove = function(path: string) files[path] = nil end,
			free = function(): number? return room end,
		})
		local store: Store.Store = { digest = sha256, places = { drive = place } }
		local function keep(): Store.Kept return Store.keep(store, "a master", "crate", "glb", { "drive" }) end
		local full = keep()
		assert(not full.ok and string.find(full.reason, "make room there first", 1, true), "it was not refused")
		expect(next(files)):toBe(nil)
		room = nil
		expect(keep().ok):toBe(true)
	end)

	it("takes Google Drive at its word only when its checksum is that of the file", function()
		local sum = Files.md5 "a master"
		expect(sum):toBe "c31d338cc5e2cfa26e05a4e28279aeb7"
		local there = `id: "1WS"\ntitle: "a"\ntrashed: false\nmd5_checksum: "{sum}"\nserver_create_date_millis: 17`
		local says = {
			[there] = "arrived",
			[string.gsub(there, sum, "0" .. string.sub(sum, 2))] = "unknown",
			[string.gsub(there, "trashed: false", "trashed: true")] = "unknown",
			[string.gsub(there, "\ntrashed: false", "")] = "unknown",
			[string.gsub(there, "\nserver.*", "")] = "unknown",
			[string.gsub(there, '"1WS"', '"another"')] = "unknown",
			[there .. "\noffline_data {\n  local_only: true\n}"] = "waiting",
			[""] = "unknown",
		}
		for note, expected in says do
			expect(GoogleDrive.arrival("1WS", note, sum)):toBe(expected)
		end
		expect(GoogleDrive.arrival("local-679", 'id: "local-679"', sum)):toBe "waiting"
		expect(GoogleDrive.arrival("", "", sum)):toBe "unknown"
	end)
end)

describe("the make command", function()
	it("carries a prop through its pauses with the compute jobs", function()
		local root = "build/make-spec"
		if fs.exists(root) then fs.removeDirectory(root, { recursive = true }) end
		local real = host {}
		local comfy = { "diffusion_models/a", "text_encoders/b", "vae/c" }
		assert(process.run({ "python", "-B", FIXTURES .. "/comfyui.py", root .. "/comfy", table.unpack(comfy) }).ok)
		local ask = { copies = HOUSE, width = 512, height = 512 }
		local function step(id: string, more: { [string]: unknown }): { [string]: unknown }
			more.id, more.uses, more.files = id, more.uses or id, { "{name}.glb" }
			return more
		end
		local settings = {
			cap = { dollars_a_month = 0 },
			services = {
				den = { connector = "desktop", blender = "no-such-blender" },
				desktop = {
					python = { paint = "python", shape = "python" },
					turn = { "python", FIXTURES .. "/worker.py" },
					environment = {
						COMFY_HOME = root .. "/comfy",
						COMFY_PYTHON = "python",
						TRELLIS_HOME = FIXTURES,
						TRELLIS_WEIGHTS = "weights",
					},
				},
			},
			jobs = {
				paint = {
					service = "desktop",
					ask = ask,
					models = { image = "a", text = "b", pixels = "c", family = "flux3" },
				},
				shape = { service = "desktop", ask = ask },
			},
			store = { shelf = { connector = "folder" } },
			workflows = {
				prop = {
					steps = { step("paint", { tries = 2, review = "director" }), step("shape", { keep = { "shelf" } }) },
				},
				built = { steps = { step("build", { uses = "recipe", files = nil }) } },
				approved = { steps = { step("shape", { from = {}, uses = "paint", review = "director" }) } },
			},
			briefs = {
				approved = {
					kind = "rigid-mesh",
					rubric = "crate",
					criteria = "It is a crate.",
					views = { "shape" },
					target = "roblox",
				},
			},
		}
		real.write(root .. "/settings.json", OrderedJson.value(settings))
		real.write(root .. "/local.json", json.serialize { store = { shelf = { folder = root .. "/shelf" } } })
		fs.createDirectory(root .. "/shelf")
		local function make(...: string): Compute.Ran
			local arguments = { "lute", "run", "compute/make.luau", "--made", root .. "/made", ... }
			local ran = process.run(arguments)
			return { ok = ran.ok, stdout = ran.stdout, stderr = ran.stderr }
		end
		local function expectSays(ran: Compute.Ran, ok: boolean, words: string)
			assert(ran.ok == ok and string.find(ran.stdout, words, 1, true), ran.stdout .. ran.stderr)
		end
		expectSays(
			make("new", "prop", "crate", "a wooden crate", "seed=7", "--settings", root .. "/settings.json"),
			true,
			"paint waits for director"
		)
		expectSays(
			make("new", "approved", "box", "a box", "--settings", root .. "/settings.json"),
			true,
			"judge it by: It is a crate."
		)
		expectSays(make("approve", "box", "shape", "1", "--by", "director"), false, "--independent")
		expectSays(
			make("approve", "box", "shape", "1", "--independent", "--by", "director"),
			true,
			"approved for delivery"
		)
		local manifest = fs.readFileToString(root .. "/made/box/manifest.json")
		assert(string.find(manifest, '"semanticId": "box"', 1, true), manifest)
		expectSays(make("drop", "box", "shape", "1", "--by", "director"), false, "set aside")
		expect(fs.exists(root .. "/made/box/manifest.json")):toBe(false)
		expect(fs.exists(root .. "/made/box/receipt.json")):toBe(false)
		expectSays(
			make("approve", "box", "shape", "1", "--independent", "--by", "director"),
			true,
			"approved for delivery"
		)
		settings.workflows.approved.steps[2] = step("more", { uses = "paint" })
		real.write(root .. "/settings.json", OrderedJson.value(settings))
		expectSays(make("adopt", "box"), false, "needs a review of more")
		expectSays(make("show", "box"), true, "shape: done")
		expectSays(make("stop", "box", "--by", "director"), true, "stopped")
		local rented = table.clone(settings)
		rented.store = { shelf = { connector = "modal" } }
		real.write(root .. "/rented/settings.json", OrderedJson.value(rented))
		expectSays(
			make("new", "prop", "far", "a crate", "--settings", root .. "/rented/settings.json"),
			false,
			"the place shelf is not a folder"
		)
		expectSays(
			make("new", "built", "hut", "a hut", "--settings", root .. "/settings.json"),
			false,
			"no-such-blender"
		)
		local two = {
			workflows = settings.workflows,
			services = { den = settings.services.den, other = { connector = "desktop", blender = "another-blender" } },
		}
		real.write(root .. "/two/settings.json", OrderedJson.value(two))
		expectSays(
			make("new", "built", "shed", "a shed", "--settings", root .. "/two/settings.json"),
			false,
			"a different `blender`"
		)
		expectSays(make("new", "prop", "crate", "another"), false, "already there")
		expectSays(make("approve", "crate", "paint", "2", "--by", "helper"), false, "waits for director")
		expectSays(make("approve", "crate", "paint", "2"), false, "--by NAME")
		expectSays(make("show", "crate"), true, "paint: review")
		expectSays(make("tidy", "crate", "--yes"), false, "still going")
		fs.removeDirectory(root .. "/shelf", { recursive = true })
		expectSays(make("approve", "crate", "paint", "2", "--by", "director"), false, "shelf is not there")
		expectSays(make "list", true, "crate: the original of shape is not in shelf yet")
		fs.createDirectory(root .. "/shelf")
		local saved = json.deserialize(fs.readFileToString(root .. "/made/crate/work.json"))
		local before = assert(Workflow.decode(saved))
		local lost = { schemaVersion = 1, workflow = before.workflow, order = before.order, events = {} }
		table.move(before.events, 1, 3, 1, lost.events)
		real.write(root .. "/made/crate/work.json", Workflow.encode(lost))
		fs.remove(root .. "/made/crate/shape-1.glb")
		real.write(FAIL, "stop")
		expectSays(make("run", "crate"), true, "done")
		fs.remove(FAIL)
		expect(fs.exists(root .. "/made/crate/scratch")):toBe(false)
		expectSays(make("show", "crate"), true, "*1  build/make-spec/made/crate/shape-1.glb")
		local models, histories = 0, 0
		local marked = fs.listDirectory(root .. "/shelf/prop")
		expect(#marked):toBe(1)
		assert(string.find(marked[1].name, "^crate%-%x+$"), marked[1].name)
		for _, entry in fs.listDirectory(`{root}/shelf/prop/{marked[1].name}`) do
			models += if string.find(entry.name, "^shape%-1%-%x+%.glb$") then 1 else 0
			histories += if string.find(entry.name, "^history%-%x+%.json$") then 1 else 0
		end
		expect(models):toBe(1)
		expect(histories >= 1):toBe(true)
		expectSays(make("arrivals", "crate"), true, "2 saved on this computer")
		local function confirm(with: string)
			local shelf = { folder = root .. "/shelf", confirm = with }
			real.write(root .. "/local.json", json.serialize { store = { shelf = shelf } })
		end
		expectSays(make("arrivals", "crat"), false, "")
		confirm "hope"
		expectSays(make "arrivals", true, "can confirm only with google-drive")
		confirm "google-drive"
		expectSays(make("arrivals", "crate"), true, "2 can't tell")
		for _, entry in fs.listDirectory(`{root}/shelf/prop/{marked[1].name}`) do
			local path = `{root}/shelf/prop/{marked[1].name}/{entry.name}`
			local sum = Files.md5(Files.read(path))
			local shape = string.find(entry.name, "shape", 1, true) ~= nil
			real.write(path .. ":user.drive.id", if shape then "local-5" else "1WS")
			real.write(
				path .. ":user.drive.itemprotostr",
				`id: "1WS"\ntrashed: false\nmd5_checksum: "{sum}"\nserver_create_date_millis: 17\n`
			)
		end
		expectSays(make "arrivals", true, "1 arrived, 1 still waiting")
		expectSays(make "arrivals", true, "still waiting just now")
		real.write(root .. "/local.json", json.serialize { store = { shelf = { folder = root .. "/shelf" } } })
		real.write(root .. "/made/crate/busy", "yesterday")
		expectSays(make("run", "crate"), false, "worked on since yesterday")
		expectSays(make("tidy", "crate", "--yes"), false, "worked on since yesterday")
		fs.remove(root .. "/made/crate/busy")
		real.write(root .. "/made/crate/mine.txt", "mine")
		expectSays(make("files", "crate"), true, "unknown  mine.txt")
		expectSays(make("files", "crate"), true, "spare  paint-1.glb")
		expectSays(make "list", true, "crate: done, today")
		expectSays(make "list", true, "box: stopped, today")
		expectSays(make("tidy", "crate"), true, "nothing is removed yet")
		expect(fs.exists(root .. "/made/crate/paint-1.glb")):toBe(true)
		expectSays(make("tidy", "crate", "--yes"), true, "removed")
		expect(fs.exists(root .. "/made/crate/paint-1.glb")):toBe(false)
		expect(fs.exists(root .. "/made/crate/shape-1.glb")):toBe(true)
		expect(fs.exists(root .. "/made/crate/mine.txt")):toBe(true)
		expectSays(make("change", "crate", "paint", "steps=9", "--by", "director"), true, "paint waits for director")
		local changed = fs.readFileToString(root .. "/made/crate/work.json")
		assert(string.find(changed, '"steps": 9', 1, true), "the change was not recorded")
		expectSays(make("show", "crate"), true, "paint-4.glb")
		local quiet = assert(Workflow.decode(json.deserialize(changed)))
		for _, event in quiet.events do
			event.at = 1e6
		end
		real.write(root .. "/made/crate/work.json", Workflow.encode(quiet))
		expectSays(make "list", true, "abandoned? go on with it or stop it")
		expectSays(make("stop", "crate", "--by", "director"), true, "stopped")
		expectSays(make("tidy", "crate"), true, "original of shape 1 is in shelf; --originals removes it")
		expect(fs.exists(root .. "/made/crate/busy")):toBe(false)
	end)
end)

return nil
