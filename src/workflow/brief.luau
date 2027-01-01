--!strict

local Generate = require "../core"
local GenerateTypes = require "../core/types"
local Read = require "./read"
local Types = require "./types"
local Validation = require "../core/validation"

local KINDS: { [string]: GenerateTypes.AssetKind } = {
	image = "image",
	texture = "texture",
	material = "material",
	animation = "animation",
	video = "video",
	["rigid-mesh"] = "rigid-mesh",
	["modular-mesh"] = "modular-mesh",
	["skinned-mesh"] = "skinned-mesh",
	audio = "audio",
	music = "music",
	voice = "voice",
	["sound-effect"] = "sound-effect",
	other = "other",
}
local FACTS: { [string]: GenerateTypes.RightsFactName } =
	{ source = "source", license = "license", owner = "owner", consent = "consent" }
local WORDS: { [string]: GenerateTypes.ReviewRequirement } = { required = "required", optional = "optional" }
local BRIEF = Validation.words "kind style description constraints rubric criteria views independence blindness"
local MORE = Validation.words "target semanticId requiredRights rights"

local function requirement(value: unknown, label: string): GenerateTypes.ReviewRequirement?
	if value == nil then return nil end
	return WORDS[Read.text(value, label)] or error(`{label} is required or optional`, 0)
end

local function read(
	workflow: Types.Workflow,
	value: unknown,
	id: string,
	words: string,
	digest: (string) -> string
): Types.Briefed
	local label = `the brief of {workflow.name}`
	local fields = Read.object(value, label)
	for field in fields do
		if not BRIEF[field] and not MORE[field] then error(`{label} has an unknown field {field}`, 0) end
	end
	local last, reviewed = "", false
	local shown: { [string]: boolean } = {}
	for _, step in workflow.steps do
		if step.judges == nil then last = step.id end
	end
	for _, step in workflow.steps do
		if step.review then shown[step.id] = true end
		reviewed = reviewed or (step.review ~= nil and (step.judges or step.id) == last)
	end
	if not reviewed then error(`{label} needs a review of {last}, the last step`, 0) end
	local kind = KINDS[Read.text(fields.kind, `{label} kind`)]
	if kind == nil then error(`{label} has an unknown kind`, 0) end
	local criteria = Read.text(fields.criteria, `{label} criteria`)
	local facts = Read.list(
		fields.requiredRights,
		`{label} requiredRights`,
		function(item: unknown, place: string)
			return FACTS[Read.text(item, place)] or error(`{place} is not source, license, owner or consent`, 0)
		end
	)
	local rights = Read.rights(fields.rights)
	for _, fact in facts do
		local stated = Validation.object((Validation.object(fields.rights) or {})[fact])
		if stated == nil or stated.state ~= "known" then
			error(`{label} requires the right {fact}, so its rights must state it`, 0)
		end
	end
	local views = Read.list(fields.views, `{label} views`, Read.text)
	for _, view in views do
		if not shown[view] then error(`{label} wants the view {view}, which is not a reviewed step`, 0) end
	end
	local brief = Generate.brief {
		id = id,
		kind = kind,
		intent = {
			role = words,
			style = Read.maybe(fields.style, `{label} style`),
			description = Read.maybe(fields.description, `{label} description`),
		},
		constraints = Read.ask(fields.constraints, `{label} constraints`),
		review = {
			rubric = Read.text(fields.rubric, `{label} rubric`),
			rubricFingerprint = digest(criteria),
			views = views,
			independence = requirement(fields.independence, `{label} independence`),
			blindness = requirement(fields.blindness, `{label} blindness`),
		},
		provenance = { requiredRightsFacts = facts },
		delivery = {
			semanticId = Read.maybe(fields.semanticId, `{label} semanticId`) or id,
			target = Read.text(fields.target, `{label} target`),
		},
	}
	return { brief = brief, criteria = criteria, rights = rights }
end

return { read = read }
