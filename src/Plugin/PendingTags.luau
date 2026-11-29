--!strict
--[[
	Source IDs assigned on the desk during a playtest, waiting to be put on the same sound in edit mode. A tag set in a
	playtest is lost at Stop, so the playtest's plugin instance writes each one here and the edit-mode instance puts it
	on the matching instance in the place: after you Apply it in Review, or by itself, as the mode setting says.

	Kept in a plugin setting, like PendingStores: shared by every instance of the plugin, seen across the playtest
	boundary within half a second, and kept through Stop and a Studio restart. Plain data only (JSON).
]]

local HttpService = game:GetService("HttpService")

local KEY = "Orchestra_PendingTags"
local MODE_KEY = "Orchestra_PlaytestIdMode"

-- How a playtest's IDs reach edit mode: wait in Review for Apply, or be applied as soon as they arrive
export type Mode = "Review" | "Apply"

export type Entry = {
	Id: string,
	-- The source ID to put on it
	SourceId: string,
	-- Where the sound is in edit mode, as names from below `game`
	Path: { string },
	ClassName: string,
	-- What the desk called it, for the Review card
	Name: string,
	Place: { PlaceId: number, Name: string },
	StoredAt: number,
}

local PendingTags = {}

function PendingTags.place(): { PlaceId: number, Name: string }
	return { PlaceId = game.PlaceId, Name = game.Name }
end

function PendingTags.isThisPlace(entry: Entry): boolean
	local here = PendingTags.place()
	return entry.Place.PlaceId == here.PlaceId and entry.Place.Name == here.Name
end

-- A new entry for `sourceId` on the sound at `path` in edit mode
function PendingTags.entry(sourceId: string, path: { string }, className: string, name: string): Entry
	return {
		Id = HttpService:GenerateGUID(false),
		SourceId = sourceId,
		Path = path,
		ClassName = className,
		Name = name,
		Place = PendingTags.place(),
		StoredAt = os.time(),
	}
end

function PendingTags.load(plugin: Plugin): { Entry }
	local ok, raw = pcall(function()
		return plugin:GetSetting(KEY)
	end)
	if not ok or typeof(raw) ~= "table" then
		return {}
	end

	local entries: { Entry } = {}
	for _, item in raw do
		if typeof(item) == "table" and typeof(item.Id) == "string" and typeof(item.SourceId) == "string" then
			table.insert(entries, item)
		end
	end
	return entries
end

function PendingTags.save(plugin: Plugin, entries: { Entry })
	plugin:SetSetting(KEY, entries)
end

-- Adds an entry, replacing an earlier one for the same sound in the same place: the last ID assigned wins
function PendingTags.put(plugin: Plugin, entry: Entry)
	local entries = PendingTags.load(plugin)
	local key = table.concat(entry.Path, "\0")
	for index = #entries, 1, -1 do
		local other = entries[index]
		if
			table.concat(other.Path, "\0") == key
			and other.Place.PlaceId == entry.Place.PlaceId
			and other.Place.Name == entry.Place.Name
		then
			table.remove(entries, index)
		end
	end
	table.insert(entries, entry)
	PendingTags.save(plugin, entries)
end

function PendingTags.remove(plugin: Plugin, id: string)
	local entries = PendingTags.load(plugin)
	for index = #entries, 1, -1 do
		if entries[index].Id == id then
			table.remove(entries, index)
		end
	end
	PendingTags.save(plugin, entries)
end

-- Calls `callback` with the entries now, and whenever they change (polled, as settings have no change event)
function PendingTags.watch(plugin: Plugin, callback: ({ Entry }) -> ()): () -> ()
	local running = true
	local last: string? = nil

	task.spawn(function()
		while running do
			local ok, raw = pcall(function()
				return plugin:GetSetting(KEY)
			end)
			local snapshot = if ok then HttpService:JSONEncode(raw or {}) else last
			if snapshot ~= last then
				last = snapshot
				callback(PendingTags.load(plugin))
			end
			task.wait(0.5)
		end
	end)

	return function()
		running = false
	end
end

function PendingTags.mode(plugin: Plugin): Mode
	local ok, value = pcall(function()
		return plugin:GetSetting(MODE_KEY)
	end)
	return if ok and value == "Apply" then "Apply" else "Review"
end

function PendingTags.setMode(plugin: Plugin, mode: Mode)
	plugin:SetSetting(MODE_KEY, mode)
end

return PendingTags
