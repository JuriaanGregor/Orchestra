--!strict
--[[
	Source IDs that presets set a mix for, but that no sound may carry any more: the sound was deleted, or its ID
	changed. They're harmless (a mix for an ID nothing carries does nothing), and Review lists them so they can be
	taken out of the presets.

	An ID can't be called orphaned from edit mode alone: the game may tag it in code, on sounds that only exist while
	it runs. So the desk records, per playtest, which IDs had live streams and where every preset's module is (a plugin
	setting, like PendingStores). An ID is listed when a preset sets it, it isn't tagged in the place, and it had no
	stream during the last playtest in this place. Review says it may still be tagged by code that didn't run.
]]

local KEY = "Orchestra_LastPlaytestSources"

export type Record = {
	Place: { PlaceId: number, Name: string },
	At: number,
	-- Source IDs that had a live stream at some point in the playtest
	Seen: { string },
	-- Every registered preset with a module, and that module's path in edit mode
	Presets: { { Name: string, Path: { string } } },
}

export type Orphan = {
	Id: string,
	-- The presets that set a mix for it
	Presets: { string },
}

local Orphans = {}

function Orphans.load(plugin: Plugin): Record?
	local ok, raw = pcall(function()
		return plugin:GetSetting(KEY)
	end)
	if not ok or typeof(raw) ~= "table" or typeof(raw.Seen) ~= "table" or typeof(raw.Presets) ~= "table" then
		return nil
	end
	return raw :: Record
end

function Orphans.save(plugin: Plugin, record: Record)
	plugin:SetSetting(KEY, record)
end

-- Whether `record` was made in this place
function Orphans.isThisPlace(record: Record): boolean
	return record.Place.PlaceId == game.PlaceId and record.Place.Name == game.Name
end

--[[
	The orphaned IDs, sorted. `definitionOf` reads the preset a module holds (Publish.read); `tagged` is the set of IDs
	tagged in the place; `find` follows a path to an instance.
]]
function Orphans.find(
	record: Record?,
	tagged: { [string]: boolean },
	find: (path: { string }) -> Instance?,
	definitionOf: (module: ModuleScript) -> { [string]: any }?
): { Orphan }
	if not record or not Orphans.isThisPlace(record) then
		return {}
	end

	local seen: { [string]: boolean } = {}
	for _, id in record.Seen do
		seen[id] = true
	end

	local byId: { [string]: Orphan } = {}
	for _, preset in record.Presets do
		local module = find(preset.Path)
		if not module or not module:IsA("ModuleScript") then
			continue
		end
		local definition = definitionOf(module)
		for id in (definition and definition.Sources) or {} do
			if typeof(id) == "string" and not tagged[id] and not seen[id] then
				local orphan = byId[id] or { Id = id, Presets = {} }
				byId[id] = orphan
				table.insert(orphan.Presets, preset.Name)
			end
		end
	end

	local list = {}
	for _, orphan in byId do
		table.sort(orphan.Presets)
		table.insert(list, orphan)
	end
	table.sort(list, function(a, b)
		return a.Id < b.Id
	end)
	return list
end

return Orphans
