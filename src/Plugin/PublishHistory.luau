--!strict
--[[
	The recent publishes, so they can be undone. Kept in a plugin setting next to the pending stores.

	Studio's undo history (ChangeHistoryService) doesn't record script source edits, however they're made, so Ctrl+Z
	can't take back a Publish into an existing module. Each publish keeps the module's previous source and the hash
	of what it wrote; Undo puts the old source back (or removes a module the publish created) only while the module
	still holds what was written, and returns the store to the pending list.
]]

local Dependencies = require(script.Parent.Dependencies)
local codec = Dependencies.codec

local PendingStores = require(script.Parent.PendingStores)

local KEY = "Orchestra_PublishHistory"
-- Publishes kept per plugin, oldest dropped first
local LIMIT = 20

export type Record = {
	Id: string,
	Preset: string,
	ModulePath: { string },
	-- The module's source before the publish; nil when the publish created the module
	PreviousSource: string?,
	-- The hash of the source the publish wrote, to tell whether the module changed since
	WrittenHash: string,
	-- The store that was published, put back on the pending list by Undo
	Entry: PendingStores.Entry,
	Place: { PlaceId: number, Name: string },
	PublishedAt: number,
}

local PublishHistory = {}

function PublishHistory.load(plugin: Plugin): { Record }
	local ok, raw = pcall(function()
		return plugin:GetSetting(KEY)
	end)
	if not ok or typeof(raw) ~= "table" then
		return {}
	end

	local records: { Record } = {}
	for _, item in raw do
		local decoded, record = pcall(codec.decode, item)
		if decoded and typeof(record) == "table" and typeof(record.Id) == "string" then
			table.insert(records, record)
		end
	end
	return records
end

local function save(plugin: Plugin, records: { Record })
	local encoded = {}
	for _, record in records do
		table.insert(encoded, codec.encode(record))
	end
	plugin:SetSetting(KEY, encoded)
end

function PublishHistory.add(plugin: Plugin, record: Record)
	local records = PublishHistory.load(plugin)
	table.insert(records, record)
	while #records > LIMIT do
		table.remove(records, 1)
	end
	save(plugin, records)
end

function PublishHistory.remove(plugin: Plugin, id: string)
	local records = PublishHistory.load(plugin)
	for index = #records, 1, -1 do
		if records[index].Id == id then
			table.remove(records, index)
		end
	end
	save(plugin, records)
end

-- This place's records, newest first
function PublishHistory.forThisPlace(plugin: Plugin): { Record }
	local here = PendingStores.place()
	local result = {}
	for _, record in PublishHistory.load(plugin) do
		if record.Place.PlaceId == here.PlaceId and record.Place.Name == here.Name then
			table.insert(result, 1, record)
		end
	end
	return result
end

return PublishHistory
