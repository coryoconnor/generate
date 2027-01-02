--!strict

local function arrival(id: string, note: string, md5: string): "arrived" | "waiting" | "unknown"
	if string.find(id, "^local%-") or string.find(note, "local_only: true", 1, true) then return "waiting" end
	local lines = "\n" .. note
	local same = id ~= "" and string.match(lines, '\nid: "([^"]+)"') == id
	local held = string.match(lines, '\nmd5_checksum: "(%x+)"') == md5
	local received = string.find(lines, "\nserver_create_date_millis: %d") ~= nil
	local trashed = string.find(lines, "\ntrashed: true", 1, true) ~= nil
	return if same and held and received and not trashed then "arrived" else "unknown"
end

return table.freeze { arrival = arrival }
