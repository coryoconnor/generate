--!strict

return {
	package = {
		name = "voidmeld/generate",
		version = "0.23.2",
		files = {
			"src/**",
			"docs/**",
			"compute/**",
			"/.agents/skills/generate/**",
			"/README.md",
			"/pkg.luau",
			"/CHANGELOG.md",
			"/LICENSE",
			"/PROVENANCE.md",
		},
		metadata = {
			description = "Asset generation for Luau: briefs, images, meshes, audio measurement, Blender, Studio and compute generation, and Roblox delivery, readback and permissions.",
			license = "MIT",
			repository = "https://github.com/voidmeld/generate",
			exports = {
				Generate = "src/core",
				Image = "src/image",
				Audio = "src/audio",
				Mesh = "src/mesh",
				Blender = "src/blender",
				Compute = "src/compute",
				Studio = "src/studio",
				Roblox = "src/roblox",
			},
		},
		dependencies = {},
		dev_dependencies = {
			verify = {
				sourceKind = "github",
				source = "https://github.com/voidmeld/verify",
				rev = "v0.35.0",
			},
		},
	},
}
