--!strict
--[[
	The stores waiting to be published, kept in a plugin setting.

	The playtest's plugin instance writes them when you Store; the edit-mode instance reads them for Review and
	removes them on Publish or Discard. Plugin settings are shared by every instance of the plugin, are seen across
	the playtest boundary within half a second, and survive Stop and a Studio restart (see the spike results in
	docs/design/capture-flow.md).

	Settings only hold JSON, so definitions go through the codec.
]]

local Dependencies = require(script.Parent.Dependencies)
local codec = Dependencies.codec

local KEY = "Orchestra_PendingStores"

export type Kind = "Update" | "New"

export type Entry = {
	Id: string,
	-- The preset's name
	Preset: string,
	-- Update: rewrite an existing module. New: create one
	Kind: Kind,
	-- The module's path in edit mode, as names from below `game`
	ModulePath: { string },
	-- Update only: the hash of the module's source when it was stored, to spot edits made since
	SourceHash: string?,
	-- The preset definition to write, plain (effects by name)
	Definition: { [string]: any },
	-- The place it was stored in, so a store isn't published into another place opened later
	Place: { PlaceId: number, Name: string },
	StoredAt: number,
}

local PendingStores = {}

function PendingStores.place(): { PlaceId: number, Name: string }
	return { PlaceId = game.PlaceId, Name = game.Name }
end

function PendingStores.isThisPlace(entry: Entry): boolean
	local here = PendingStores.place()
	return entry.Place.PlaceId == here.PlaceId and entry.Place.Name == here.Name
end

function PendingStores.load(plugin: Plugin): { Entry }
	local ok, raw = pcall(function()
		return plugin:GetSetting(KEY)
	end)
	if not ok or typeof(raw) ~= "table" then
		return {}
	end

	local entries: { Entry } = {}
	for _, item in raw do
		local decoded, entry = pcall(codec.decode, item)
		if decoded and typeof(entry) == "table" and typeof(entry.Id) == "string" then
			table.insert(entries, entry)
		else
			warn("Orchestra: skipped a pending store that couldn't be read")
		end
	end

	return entries
end

function PendingStores.save(plugin: Plugin, entries: { Entry })
	local encoded = {}
	for _, entry in entries do
		table.insert(encoded, codec.encode(entry))
	end

	plugin:SetSetting(KEY, encoded)
end

-- Adds an entry, replacing an earlier one for the same preset in the same place: the last Store wins
function PendingStores.put(plugin: Plugin, entry: Entry)
	local entries = PendingStores.load(plugin)
	for index = #entries, 1, -1 do
		local other = entries[index]
		if
			other.Preset == entry.Preset
			and other.Place.PlaceId == entry.Place.PlaceId
			and other.Place.Name == entry.Place.Name
		then
			table.remove(entries, index)
		end
	end

	table.insert(entries, entry)
	PendingStores.save(plugin, entries)
end

function PendingStores.find(plugin: Plugin, preset: string): Entry?
	for _, entry in PendingStores.load(plugin) do
		if entry.Preset == preset and PendingStores.isThisPlace(entry) then
			return entry
		end
	end
	return nil
end

function PendingStores.remove(plugin: Plugin, id: string)
	local entries = PendingStores.load(plugin)
	for index = #entries, 1, -1 do
		if entries[index].Id == id then
			table.remove(entries, index)
		end
	end
	PendingStores.save(plugin, entries)
end

-- Calls `callback` with the entries now, and whenever they change (polled, as settings have no change event)
function PendingStores.watch(plugin: Plugin, callback: ({ Entry }) -> ()): () -> ()
	local running = true
	local last: string? = nil

	task.spawn(function()
		while running do
			local ok, raw = pcall(function()
				return plugin:GetSetting(KEY)
			end)
			local snapshot = if ok then game:GetService("HttpService"):JSONEncode(raw or {}) else last
			if snapshot ~= last then
				last = snapshot
				callback(PendingStores.load(plugin))
			end
			task.wait(0.5)
		end
	end)

	return function()
		running = false
	end
end

return PendingStores
