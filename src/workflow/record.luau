--!strict

local Generate = require "../core"
local State = require "./state"
local Types = require "./types"

export type Run = { host: string, environment: { [string]: string }, role: string? }

local function references(made: Types.Made): { Generate.ArtifactRef }
	local result: { Generate.ArtifactRef } = {}
	for index, file in made.files do
		result[index] = { id = file.artifact.id, digest = file.artifact.digest, digestAlgorithm = "sha256" }
	end
	return result
end

local function judgedFiles(judged: Types.Made, shown: Types.Made): { Generate.ArtifactRef }
	if judged == shown then return references(judged) end
	local seen: { [string]: boolean } = {}
	for _, file in shown.files do
		for _, parent in file.derivation.parents do
			seen[parent.artifactDigest or ""] = true
		end
	end
	local result: { Generate.ArtifactRef } = {}
	for _, reference in references(judged) do
		if seen[reference.digest] then table.insert(result, reference) end
	end
	return result
end

local function packetOf(
	work: Types.Work,
	brief: Generate.Brief,
	plan: Generate.Plan,
	view: Types.View,
	judged: Types.Made,
	shown: Types.Made
): Generate.ReviewPacket
	local evidence: { Generate.EvidenceRef } = {}
	for index, reference in references(shown) do
		evidence[index] = {
			id = reference.id,
			digest = reference.digest,
			digestAlgorithm = "sha256",
			view = view.step.id,
			role = "candidate",
		}
	end
	local invocation = judged.files[1].derivation.invocation
	return Generate.reviewPacket({
		id = `{work.order.id}/{view.step.id}/{shown.number}`,
		candidate = {
			candidateId = `{work.order.id}/{judged.step}`,
			revision = judged.number,
			producer = if invocation then invocation.tool else judged.step,
			artifacts = judgedFiles(judged, shown),
		},
		evidence = evidence,
		rubric = brief.review.rubric,
		requestedViews = brief.review.views,
		captureEnvironment = { workflow = work.workflow.name, step = view.step.id },
	}, {
		briefId = brief.id,
		briefFingerprint = plan.briefFingerprint,
		planFingerprint = plan.fingerprint,
		stageId = view.step.id,
	})
end

local function decisionOf(
	packet: Generate.ReviewPacket,
	event: Types.Decided,
	role: string
): Generate.ReviewDecision
	return Generate.reviewDecision {
		packetId = packet.id,
		packetFingerprint = packet.fingerprint,
		candidateFingerprint = packet.candidate.fingerprint,
		evidenceFingerprint = packet.evidenceFingerprint,
		rubric = packet.rubric,
		actor = event.actor,
		role = role,
		context = event.context,
		blind = event.blind,
		certainty = event.certainty,
		verdict = "approved",
		reasons = if event.note then { event.note } else {},
	}
end

local function receipt(work: Types.Work, brief: Generate.Brief, run: Run): Generate.Receipt
	if work.order.briefFingerprint ~= Generate.briefFingerprint(brief) then
		error("Generate.receipt needs the brief that the work was opened with, so that reviews judged its rubric", 2)
	end
	local views = State.views(work)
	local byId: { [string]: Types.Made } = {}
	local final = ""
	local stages: { Generate.StageDraft } = {}
	for index, view in views do
		local step = view.step
		if view.chosen == nil then error(`Generate.receipt needs finished work; {step.id} is not done`, 2) end
		byId[step.id] = view.chosen
		if step.judges == nil then final = step.id end
		stages[index] = {
			id = step.id,
			operation = if step.judges then "review" elseif #step.from > 0 then "transform" else "generate",
			dependsOn = step.from,
			parameters = { uses = step.uses },
		}
	end
	local plan = Generate.plan(brief, stages)
	local records: { Generate.StageRecord } = {}
	local first, last = math.huge, 0
	for index, view in views do
		local step, chosen = view.step, byId[view.step.id]
		local inputs: { Generate.Artifact }, artifacts: { Generate.Artifact } = {}, {}
		local derivations: { Generate.Derivation }, invocations: { Generate.Invocation } = {}, {}
		for _, input in view.inputs do
			for _, file in input.files do
				table.insert(inputs, file.artifact)
			end
		end
		for order, file in chosen.files do
			local artifact = table.clone(file.artifact)
			if step.id == final and order == 1 then artifact.semanticId = brief.delivery.semanticId end
			table.insert(artifacts, artifact)
			table.insert(derivations, file.derivation)
		end
		local cost, seconds, began = 0, 0, math.huge
		local batches: { [number]: boolean } = {}
		for _, event in work.events do
			if event.type ~= "made" or event.step ~= step.id then continue end
			cost += event.costMicros
			if not batches[event.at] then
				seconds += event.seconds
			end
			batches[event.at] = true
			began = math.min(began, event.at)
			first = math.min(first, event.at)
			last = math.max(last, event.at + math.round(event.seconds * 1e6))
			local invocation = if event.files[1] then event.files[1].derivation.invocation else nil
			if invocation then table.insert(invocations, invocation) end
		end
		local event = view.approval
		local packet: Generate.ReviewPacket?, decisions: { Generate.ReviewDecision } = nil, {}
		if event then
			local judged = if step.judges then byId[step.judges] else chosen
			local bound = packetOf(work, brief, plan, view, judged, chosen)
			packet = bound
			decisions = { decisionOf(bound, event, run.role or "reviewer") }
		end
		records[index] = {
			id = step.id,
			operation = plan.stages[index].operation,
			status = "returned",
			startedMicros = began,
			durationMicros = math.round(seconds * 1e6),
			inputArtifacts = inputs,
			artifacts = artifacts,
			invocations = invocations,
			reviewPacket = packet,
			decisions = decisions,
			derivations = derivations,
			idempotencyKey = `{work.order.id}/{step.id}/{chosen.key}`,
			metadata = { number = chosen.number },
			costMicros = cost,
		}
	end
	return Generate.receipt {
		id = `{work.order.id}/{work.workflow.name}`,
		brief = brief,
		plan = plan,
		host = run.host,
		environment = run.environment,
		startedMicros = first,
		durationMicros = last - first,
		stages = records,
	}
end

return { receipt = receipt }
