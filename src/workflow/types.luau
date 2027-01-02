--!strict

local Generate = require "../core"
local GenerateTypes = require "../core/types"
local Store = require "../store"

export type Fields = { [string]: unknown }
export type Step = {
	id: string,
	uses: string,
	from: { string },
	tries: number,
	review: string?,
	judges: string?,
	keep: { string },
	files: { string },
	ask: Fields,
}
export type Workflow = { name: string, content: string?, steps: { Step } }
export type Order = {
	id: string,
	words: string,
	seed: number?,
	metres: number?,
	ask: { [string]: Fields }?,
	rights: GenerateTypes.RightsFactsDraft?,
	briefFingerprint: string?,
	mark: string?,
}
export type Briefed = {
	brief: Generate.Brief,
	criteria: string,
	rights: GenerateTypes.RightsFactsDraft?,
}
export type File = { artifact: Generate.Artifact, derivation: Generate.Derivation }
export type Made = {
	type: "made",
	at: number,
	step: string,
	key: string,
	basis: string,
	number: number,
	seed: number,
	files: { File },
	ask: Fields,
	seconds: number,
	costMicros: number,
	problem: string?,
}
export type Action = "approve" | "again" | "change" | "drop" | "stop"
export type Decision = {
	step: string,
	action: Action,
	actor: string,
	number: number?,
	ask: Fields?,
	note: string?,
	context: GenerateTypes.ReviewContextKind?,
	blind: boolean?,
	certainty: Generate.Certainty?,
}
export type Decided = {
	type: "decided",
	at: number,
	step: string,
	key: string,
	basis: string,
	action: Action,
	actor: string,
	number: number?,
	ask: Fields,
	note: string?,
	context: GenerateTypes.ReviewContextKind,
	blind: boolean,
	certainty: Generate.Certainty,
}
export type Kept = { type: "kept", at: number, step: string, number: number, place: string, names: { string } }
export type Cleared = { type: "cleared", at: number, step: string, number: number, place: string? }
export type Logged = { type: "logged", at: number, place: string, name: string, digest: string }
export type Event = Made | Decided | Kept | Cleared | Logged
export type Standing = "used" | "waiting" | "spare" | "replaced" | "dropped" | "unusable" | "abandoned" | "removed"
export type Item = { made: Made, standing: Standing, places: { string } }
export type Original = {
	place: string,
	name: string,
	since: number,
	arrival: Store.Arrival,
	problem: string?,
}
export type Removal = { path: string, place: string?, why: string, bytes: number, problem: string? }
export type Work = { schemaVersion: number, workflow: Workflow, order: Order, events: { Event } }
export type Status = "blocked" | "make" | "review" | "stuck" | "done"
export type View = {
	step: Step,
	status: Status,
	key: string,
	basis: string,
	ask: Fields,
	inputs: { Made },
	candidates: { Made },
	dropped: { Made },
	chosen: Made?,
	approval: Decided?,
	problem: string?,
	tried: number,
	missing: number,
}
export type Option = { number: number, seed: number }
export type Input = { step: string, file: string, bytes: string, artifact: Generate.Artifact }
export type Call = {
	id: string,
	step: Step,
	content: string?,
	ask: Fields,
	words: string,
	metres: number?,
	rights: GenerateTypes.RightsFactsDraft?,
	options: { Option },
	inputs: { Input },
	folder: string,
}
export type Reply =
	{ ok: true, made: { { File } }, problems: { [number]: string }?, seconds: number, costMicros: number }
	| { ok: false, waiting: boolean, reason: string }
export type Maker = {
	run: (call: Call) -> Reply,
	fields: { [string]: boolean }?,
	ready: ((content: string?) -> string?)?,
	single: boolean?,
}
export type Config = {
	folder: string,
	makers: { [string]: Maker },
	store: Store.Store?,
	exists: (path: string) -> boolean,
	read: (path: string) -> string,
	write: (path: string, bytes: string) -> (),
	remove: (path: string) -> (),
	digest: (bytes: string) -> string,
	now: () -> number,
	tell: ((step: string, text: string) -> ())?,
	save: (work: Work) -> (),
}
export type Progress =
	{ state: "done" | "stopped", work: Work }
	| { state: "waiting", work: Work, step: string, who: string, reason: string }
	| { state: "failed", work: Work, step: string, reason: string }

return nil
