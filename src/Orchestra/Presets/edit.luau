--!strict
--[[
	Live edits to a preset, and turning them back into a definition. Pure, so it is easy to test.

	- The edit functions change a working copy of one definition in place, the way a desk move would: a volume, a
	  transition field, an insert property, adding or removing an insert. The copy stays a valid definition, so the
	  caller can register it and hear the result.
	- diff compares two resolved mixes, the preset's parent chain and the preset itself, and returns the smallest
	  Buses / Main / Transition that turn one into the other. That is what Store writes: only what differs from the
	  parent, so Mobile stays a small override of Base. A value the parent chain doesn't set is kept even when it
	  equals the default, since a lower layer can set it to something else.
	- A chain key is a bus name, "Main", or a source ID (`Footsteps-KAFMR`): bus names can't look like one.
	- isHeld tells whether a value set by `source` overrides the edit target, so editing it there would change
	  nothing you can hear.
]]

-- Instance requires: Jest 3.10 doesn't support require-by-string, and edit.spec loads this module
local resolve = require(script.Parent.resolve)
local ids = require(script.Parent.Parent.Sources.ids)

type Definition = resolve.Definition
type Gain = resolve.Gain
type InsertEntry = resolve.InsertEntry
type Resolved = resolve.Resolved
type ResolvedGain = resolve.ResolvedGain
type ResolvedInsert = resolve.ResolvedInsert

export type Changes = {
	Transition: resolve.Transition?,
	Buses: { [string]: Gain }?,
	Main: Gain?,
	Sources: { [string]: Gain }?,
}

-- The chain key for the Main layer; anything else is a bus name
local MAIN = "Main"

local TRANSITION_FIELDS = { "Time", "EasingStyle", "EasingDirection" }

-- Numbers that went through a tween or a slider can be a hair off
local EPSILON = 1e-6

local function same(a: any, b: any): boolean
	if typeof(a) == "number" and typeof(b) == "number" then
		return math.abs(a - b) <= EPSILON
	end

	return a == b
end

-- Whether a chain key names a source (by its source ID) rather than a bus or Main
local function isSource(chain: string): boolean
	return ids.isValid(chain)
end

local function gainOf(definition: Definition, chain: string): Gain
	if chain == MAIN then
		local main = definition.Main or {}
		definition.Main = main
		return main
	end

	if isSource(chain) then
		local sources = definition.Sources or {}
		definition.Sources = sources

		local gain = sources[chain] or {}
		sources[chain] = gain
		return gain
	end

	local buses = definition.Buses or {}
	definition.Buses = buses

	local gain = buses[chain] or {}
	buses[chain] = gain
	return gain
end

local function entriesOf(definition: Definition, chain: string): { InsertEntry }
	local gain = gainOf(definition, chain)
	local entries = gain.Inserts or {}
	gain.Inserts = entries
	return entries
end

-- The index of the last entry for `id`, or nil
local function lastEntry(entries: { InsertEntry }, id: string): number?
	for index = #entries, 1, -1 do
		if entries[index].Id == id then
			return index
		end
	end

	return nil
end

---------------------------------------------------------------------
-- Edits

local function setVolume(definition: Definition, chain: string, volume: number)
	gainOf(definition, chain).Volume = volume
end

-- Sets the name the desk shows for a source; nil takes this preset's name off
local function setSourceName(definition: Definition, id: string, name: string?)
	assert(isSource(id), string.format("'%s' isn't a source ID", id))
	gainOf(definition, id).Name = name
end

-- `chain` nil sets the preset's own Transition; a bus name or Main sets that bus's
local function setTransition(definition: Definition, chain: string?, field: string, value: any)
	assert(table.find(TRANSITION_FIELDS, field), string.format("Unknown transition field '%s'", field))

	local transition: { [string]: any }
	if chain then
		local gain = gainOf(definition, chain)
		transition = (gain.Transition or {}) :: any
		gain.Transition = transition :: any
	else
		transition = (definition.Transition or {}) :: any
		definition.Transition = transition :: any
	end

	transition[field] = value
end

-- Sets a property of an insert in the chain: on this preset's own entry for it, or on a new override entry for an
-- inherited insert. `Bypass` goes on the entry's Bypass field.
local function setInsertProp(definition: Definition, chain: string, id: string, prop: string, value: any)
	local entries = entriesOf(definition, chain)
	local index = lastEntry(entries, id)

	local entry: InsertEntry
	if index and entries[index].Remove then
		error(string.format("Insert '%s' is removed by preset '%s'", id, definition.Name), 0)
	elseif index then
		entry = entries[index]
	else
		entry = { Id = id }
		table.insert(entries, entry)
	end

	if prop == "Bypass" then
		entry.Bypass = value
	else
		local props = entry.Props or {}
		entry.Props = props
		props[prop] = value
	end
end

-- Adds a new insert, after the insert named by `after` or at the end. The caller checks that the Id isn't already in
-- the chain: resolve would read an entry for an inherited Id as an override.
local function addInsert(definition: Definition, chain: string, id: string, effect: any, after: string?)
	local entries = entriesOf(definition, chain)
	local index = lastEntry(entries, id)
	if index and not entries[index].Remove then
		error(string.format("Preset '%s' already has insert '%s'", definition.Name, id), 0)
	end

	table.insert(entries, { Id = id, Effect = effect, After = after })
end

-- Takes an insert out. One this preset added loses its entries (entries placed after it move to its place); an
-- inherited one gets a Remove entry, replacing this preset's overrides of it.
local function removeInsert(definition: Definition, chain: string, id: string)
	local entries = entriesOf(definition, chain)

	-- Entries after the last Remove of this Id are about the insert as it is now
	local start = 1
	for index = #entries, 1, -1 do
		if entries[index].Id == id and entries[index].Remove then
			start = index + 1
			break
		end
	end

	local addIndex = nil
	for index = start, #entries do
		local entry = entries[index]
		if entry.Id == id and entry.Effect ~= nil then
			addIndex = index
			break
		end
	end

	if addIndex then
		local after = entries[addIndex].After
		for index = #entries, start, -1 do
			if entries[index].Id == id then
				table.remove(entries, index)
			end
		end

		for _, entry in entries do
			if entry.After == id then
				entry.After = after
			end
		end

		return
	end

	if start > 1 then
		error(string.format("Insert '%s' is already removed by preset '%s'", id, definition.Name), 0)
	end

	for index = #entries, 1, -1 do
		if entries[index].Id == id then
			table.remove(entries, index)
		end
	end

	table.insert(entries, { Id = id, Remove = true })
end

---------------------------------------------------------------------
-- Diff

local function findInsert(inserts: { ResolvedInsert }, id: string): ResolvedInsert?
	for _, insert in inserts do
		if insert.Id == id then
			return insert
		end
	end

	return nil
end

-- Transition fields `target` sets that `parent` doesn't set the same, or nil when there are none
local function diffTransition(parent: { [string]: any }, target: { [string]: any }): resolve.Transition?
	local result: { [string]: any } = {}
	for _, field in TRANSITION_FIELDS do
		local value = target[field]
		if value ~= nil and not same(parent[field], value) then
			result[field] = value
		end
	end

	return if next(result) then result :: any else nil
end

local function diffInserts(parent: { ResolvedInsert }, target: { ResolvedInsert }): { InsertEntry }
	local entries: { InsertEntry } = {}

	-- An inherited insert the target still has: same type, added by the same preset (not removed and added back)
	local function kept(insert: ResolvedInsert): ResolvedInsert?
		local current = findInsert(target, insert.Id)
		if current and current.Effect == insert.Effect and current.AddedBy == insert.AddedBy then
			return current
		end
		return nil
	end

	for _, insert in parent do
		if not kept(insert) then
			table.insert(entries, { Id = insert.Id, Remove = true })
		end
	end

	local previous: string? = nil
	for _, insert in target do
		local inherited = findInsert(parent, insert.Id)
		local isOverride = inherited ~= nil and kept(inherited) ~= nil

		if isOverride then
			local base = inherited :: ResolvedInsert
			local entry: InsertEntry = { Id = insert.Id }
			local props: { [string]: any } = {}

			for key, value in insert.Props do
				if base.Sources[key] ~= nil and same(base.Props[key], value) then
					continue
				end

				if key == "Bypass" then
					entry.Bypass = value
				else
					props[key] = value
				end
			end

			if next(props) then
				entry.Props = props
			end

			if entry.Props or entry.Bypass ~= nil then
				table.insert(entries, entry)
			end
		else
			local props = table.clone(insert.Props)
			local bypass = props.Bypass
			props.Bypass = nil

			table.insert(entries, {
				Id = insert.Id,
				Effect = insert.Effect,
				Props = if next(props) then props else nil,
				Bypass = bypass,
				-- New inserts are placed after their neighbour in the target. One at the front of a chain that keeps
				-- inherited inserts can't be placed there, and ends up after them
				After = previous,
			})
		end

		previous = insert.Id
	end

	return entries
end

local function diffGain(parent: ResolvedGain, target: ResolvedGain): Gain?
	local gain: Gain = {}

	-- Sources only; buses never have a Name
	if target.Sources.Name ~= nil and (parent.Sources.Name == nil or parent.Name ~= target.Name) then
		gain.Name = target.Name
	end

	if target.Sources.Volume ~= nil and (parent.Sources.Volume == nil or not same(parent.Volume, target.Volume)) then
		gain.Volume = target.Volume
	end

	local inserts = diffInserts(parent.Inserts, target.Inserts)
	if #inserts > 0 then
		gain.Inserts = inserts
	end

	gain.Transition = diffTransition(parent.BusTransition :: any, target.BusTransition :: any)

	return if next(gain) then gain else nil
end

-- A source no layer mentions: what diff compares a new one with
local function untouched(): ResolvedGain
	return {
		Volume = 1,
		Inserts = {},
		Transition = { Time = 0.5 },
		Sources = { Transition = {} },
		BusTransition = {},
	}
end

-- The changes that turn `parent` into `target`, both resolved over the same buses. For Store, `parent` is the preset's
-- Extends chain alone (or nothing) and `target` the edited preset; for an edits-only layer, `parent` is the preset as
-- stored.
local function diff(parent: Resolved, target: Resolved): Changes
	local changes: Changes = {}

	changes.Transition = diffTransition(parent.LayerTransition :: any, target.LayerTransition :: any)

	local buses: { [string]: Gain } = {}
	for bus, gain in target.Buses do
		local parentGain = parent.Buses[bus]
		if parentGain then
			local changed = diffGain(parentGain, gain)
			if changed then
				buses[bus] = changed
			end
		end
	end
	if next(buses) then
		changes.Buses = buses
	end

	changes.Main = diffGain(parent.Main, target.Main)

	-- A source the parent doesn't mention is compared with an untouched one
	local sources: { [string]: Gain } = {}
	for id, gain in target.Sources do
		local changed = diffGain(parent.Sources[id] or untouched(), gain)
		if changed then
			sources[id] = changed
		end
	end
	if next(sources) then
		changes.Sources = sources
	end

	return changes
end

---------------------------------------------------------------------
-- Ownership

local function lastIndex(layers: { string }, name: string): number?
	for index = #layers, 1, -1 do
		if layers[index] == name then
			return index
		end
	end

	return nil
end

-- Whether a value set by `source` overrides edits to `target`: `source` is merged after the last place `target` is.
-- `layers` is a resolved mix's Layers. A value no preset set (`source` nil) is never held.
local function isHeld(layers: { string }, target: string, source: string?): boolean
	if source == nil or source == target then
		return false
	end

	local targetIndex = lastIndex(layers, target)
	local sourceIndex = lastIndex(layers, source)
	if not targetIndex or not sourceIndex then
		return false
	end

	return sourceIndex > targetIndex
end

return table.freeze({
	MAIN = MAIN,
	isSource = isSource,
	setVolume = setVolume,
	setSourceName = setSourceName,
	setTransition = setTransition,
	setInsertProp = setInsertProp,
	addInsert = addInsert,
	removeInsert = removeInsert,
	diff = diff,
	isHeld = isHeld,
})
