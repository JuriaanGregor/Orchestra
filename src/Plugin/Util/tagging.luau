--!strict
--[[
	Pure helpers for tagging sounds with source IDs in the plugin: what a sound is called, what can carry an ID, and
	the line of code to add for a sound the game creates itself.
]]

-- What can carry a source ID: the streams that start a sound, and emitters (see Orchestra.Sources)
local TAGGABLE = {
	AudioPlayer = true,
	AudioTextToSpeech = true,
	AudioDeviceInput = true,
	AudioEmitter = true,
}

-- Names Roblox gives new instances: a sound called this is named after its parent instead
local DEFAULT_NAMES = {
	AudioPlayer = true,
	AudioTextToSpeech = true,
	AudioDeviceInput = true,
	AudioEmitter = true,
}

local tagging = {}

function tagging.isTaggable(className: string): boolean
	return TAGGABLE[className] == true
end

-- What to call a sound: its own name, or its parent's when it still has the default name
function tagging.displayName(name: string, className: string, parentName: string?): string
	if (DEFAULT_NAMES[name] or name == className) and parentName then
		return parentName
	end
	return name
end

-- What to name a new ID for several sounds tagged together: the first one's name without its number ("Lantern2"
-- becomes "Lantern"), since the ID names them all
function tagging.groupName(name: string, count: number): string
	if count <= 1 then
		return name
	end
	local base = string.match(name, "^(.-)[%s_%-]*%d+$")
	return if base and base ~= "" then base else name
end

--[[
	Which streams of one source play a different sound from the rest, most likely a Studio Duplicate that kept the ID.
	`assets` is each stream's sound (its asset, or several joined), in order. The most common one is taken as the
	source's; the others are odd. Returns whether the streams differ at all, and per stream whether it's odd.
]]
function tagging.oddOnes(assets: { string }): (boolean, { boolean })
	local counts: { [string]: number } = {}
	local order: { string } = {}
	for _, asset in assets do
		if not counts[asset] then
			counts[asset] = 0
			table.insert(order, asset)
		end
		counts[asset] += 1
	end

	local odd: { boolean } = {}
	if #order <= 1 then
		for index in assets do
			odd[index] = false
		end
		return false, odd
	end

	-- The most common sound; on a tie, the one the first stream plays
	local main = order[1]
	for _, asset in order do
		if counts[asset] > counts[main] then
			main = asset
		end
	end
	for index, asset in assets do
		odd[index] = asset ~= main
	end
	return true, odd
end

-- The line to add where the game creates the sound, for one that isn't in the place
function tagging.codeLine(sourceId: string, className: string): string
	return string.format(
		'Orchestra.Sources:Tag(%s, "%s")',
		string.lower(string.sub(className, 6, 6)) .. string.sub(className, 7),
		sourceId
	)
end

return table.freeze(tagging)
