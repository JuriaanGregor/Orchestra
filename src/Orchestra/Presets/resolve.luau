--!strict
--[[
	Merges preset layers into one resolved mix. Pure: no Roblox services, no side effects, so it is easy to test.

	Each layer is a preset name. A layer is expanded into its `Extends` chain, root first, and the layers are merged in
	order: later values replace earlier ones. Anything no layer sets keeps its default (volume 1, no inserts).

	Insert lists merge by `Id`:
	- a known Id merges its `Props` and `Bypass` into the insert
	- a new Id adds an insert (it needs an `Effect`), after the insert named by `After`, or at the end
	- `Remove = true` takes an insert out
	An insert keeps the type and position it was added with: changing either means removing it and adding a new Id.

	Transitions resolve per bus (and for Main), field by field, the most specific level winning:
	1. a bus's own `Transition` (`Buses.Music.Transition`, `Main.Transition`) in any layer
	2. a layer's `Transition`
	3. the global default passed in `options.Transition`, then 0.5 seconds
	Within a level, the later layer wins.

	Sources (the game's sounds, by source ID, see Orchestra.Sources) merge like buses: volume, inserts and transition,
	plus a display `Name`, later layers winning. Unlike buses they aren't declared up front: an ID any layer mentions
	is in the mix, and one no layer mentions isn't. A source's transition resolves like a bus's: its own, then the
	layer's, then the global default.

	Every value also records the preset that set it (`Sources`), so callers can tell a value a preset set from a
	default, and which layer holds it.
]]

export type InsertEntry = {
	Id: string,
	-- An Enums.Effect or Enums.Transform item
	Effect: any?,
	Props: { [string]: any }?,
	Bypass: boolean?,
	Remove: boolean?,
	After: string?,
}

export type Gain = {
	-- Sources only: the name the desk shows for the source
	Name: string?,
	Volume: number?,
	Inserts: { InsertEntry }?,
	Transition: Transition?,
}

export type Transition = {
	Time: number?,
	EasingStyle: Enum.EasingStyle?,
	EasingDirection: Enum.EasingDirection?,
}

export type Device = "Mobile" | "Desktop" | "Console"

export type Definition = {
	Name: string,
	Extends: string?,
	Device: Device?,
	Transition: Transition?,
	Buses: { [string]: Gain }?,
	Main: Gain?,
	-- By source ID
	Sources: { [string]: Gain }?,
}

export type ResolvedInsert = {
	Id: string,
	Effect: any,
	-- Every property a layer set, `Bypass` included
	Props: { [string]: any },
	-- The preset that last set each property
	Sources: { [string]: string },
	-- The preset that added the insert: it owns the insert's place in the chain
	AddedBy: string,
}

export type TransitionField = "Time" | "EasingStyle" | "EasingDirection"

-- Where a transition field came from: a bus's own Transition, a layer's, the global default, or the built-in one
export type TransitionSource = {
	Level: "Bus" | "Layer" | "Global" | "Default",
	-- The preset that set it, for the Bus and Layer levels
	Preset: string?,
}

export type ResolvedTransition = {
	Time: number,
	EasingStyle: Enum.EasingStyle?,
	EasingDirection: Enum.EasingDirection?,
}

export type ResolvedGain = {
	-- Sources only: the display name a layer set, or nil
	Name: string?,
	Volume: number,
	Inserts: { ResolvedInsert },
	-- The transition this bus (or Main) tweens with, every level merged
	Transition: ResolvedTransition,
	Sources: {
		-- The preset that set Volume; nil when it's the default
		Volume: string?,
		-- Sources only: the preset that set Name
		Name: string?,
		Transition: { [string]: TransitionSource },
	},
	-- Only the fields a bus-level Transition set, and their presets
	BusTransition: Transition,
}

export type Options = {
	-- The global default transition: Orchestra:Start({ Transition = ... })
	Transition: Transition?,
}

export type Resolved = {
	-- The preset names merged, in order, each with its Extends chain expanded root first
	Layers: { string },
	Buses: { [string]: ResolvedGain },
	Main: ResolvedGain,
	-- Every source a layer mentions, by source ID
	Sources: { [string]: ResolvedGain },
	-- The layer-level transition over the global default: what a bus without its own Transition uses
	Transition: ResolvedTransition,
	-- Only the fields a layer-level Transition set
	LayerTransition: Transition,
	-- The preset that set each LayerTransition field
	LayerTransitionSources: { [string]: string },
}

local DEFAULT_TRANSITION_TIME = 0.5

local TRANSITION_FIELDS: { TransitionField } = { "Time", "EasingStyle", "EasingDirection" }

local function effectName(effect: any): string
	return if typeof(effect) == "table" and typeof(effect.Name) == "string" then effect.Name else tostring(effect)
end

-- Returns the preset and everything it extends, root first. Errors on an unknown preset or an Extends cycle.
local function expand(registry: { [string]: Definition }, name: string): { Definition }
	local chain: { Definition } = {}
	local path: { string } = {}
	local current: string? = name

	while current do
		if table.find(path, current) then
			table.insert(path, current)
			error(string.format("Preset Extends cycle: %s", table.concat(path, " -> ")), 0)
		end

		local definition = registry[current]
		if not definition then
			if #path == 0 then
				error(string.format("Unknown preset '%s'", current), 0)
			end

			error(string.format("Preset '%s' extends unknown preset '%s'", path[#path], current), 0)
		end

		table.insert(path, current)
		table.insert(chain, 1, definition)
		current = definition.Extends
	end

	return chain
end

local function findInsert(inserts: { ResolvedInsert }, id: string): number?
	for index, insert in inserts do
		if insert.Id == id then
			return index
		end
	end

	return nil
end

-- Merges one preset's insert entries into `inserts`, in place. `where` names the bus for error messages.
local function mergeInserts(inserts: { ResolvedInsert }, entries: { InsertEntry }, presetName: string, where: string)
	local function fail(message: string, ...: any)
		error(string.format("Preset '%s', %s: " .. message, presetName, where, ...), 0)
	end

	for _, entry in entries do
		local index = findInsert(inserts, entry.Id)

		if entry.Remove then
			if entry.Effect ~= nil or entry.Props ~= nil or entry.Bypass ~= nil or entry.After ~= nil then
				fail("insert '%s' has Remove and other fields; Remove takes only the Id", entry.Id)
			end

			if not index then
				fail("removes insert '%s', which isn't there", entry.Id)
			end

			table.remove(inserts, index :: number)
			continue
		end

		if index then
			local insert = inserts[index]

			if entry.Effect ~= nil and entry.Effect ~= insert.Effect then
				fail(
					"changes insert '%s' from %s to %s; remove it and add one with a new Id",
					entry.Id,
					effectName(insert.Effect),
					effectName(entry.Effect)
				)
			end

			if entry.After ~= nil then
				fail("moves insert '%s' with After; an insert keeps the position it was added with", entry.Id)
			end

			if entry.Props then
				for key, value in entry.Props do
					insert.Props[key] = value
					insert.Sources[key] = presetName
				end
			end

			if entry.Bypass ~= nil then
				insert.Props.Bypass = entry.Bypass
				insert.Sources.Bypass = presetName
			end

			continue
		end

		if entry.Effect == nil then
			fail("adds insert '%s' without an Effect", entry.Id)
		end

		local insert: ResolvedInsert =
			{ Id = entry.Id, Effect = entry.Effect, Props = {}, Sources = {}, AddedBy = presetName }

		if entry.Props then
			for key, value in entry.Props do
				insert.Props[key] = value
				insert.Sources[key] = presetName
			end
		end

		if entry.Bypass ~= nil then
			insert.Props.Bypass = entry.Bypass
			insert.Sources.Bypass = presetName
		end

		if entry.After ~= nil then
			local after = findInsert(inserts, entry.After)
			if not after then
				fail("places insert '%s' after '%s', which isn't there", entry.Id, entry.After)
			end

			table.insert(inserts, (after :: number) + 1, insert)
		else
			table.insert(inserts, insert)
		end
	end
end

local function newGain(): ResolvedGain
	return {
		Volume = 1,
		Inserts = {},
		Transition = { Time = DEFAULT_TRANSITION_TIME },
		Sources = { Transition = {} },
		BusTransition = {},
	}
end

local function resolve(
	registry: { [string]: Definition },
	layers: { string },
	busNames: { string },
	options: Options?
): Resolved
	local global: Transition = if options and options.Transition then options.Transition else {}

	local resolved: Resolved = {
		Layers = {},
		Buses = {},
		Main = newGain(),
		Sources = {},
		Transition = { Time = DEFAULT_TRANSITION_TIME },
		LayerTransition = {},
		LayerTransitionSources = {},
	}

	for _, bus in busNames do
		resolved.Buses[bus] = newGain()
	end

	-- The preset that set each bus-level transition field, by gain
	local busTransitionSources: { [ResolvedGain]: { [string]: string } } = {}

	local function mergeGain(target: ResolvedGain, gain: Gain, presetName: string, where: string)
		if gain.Volume ~= nil then
			target.Volume = gain.Volume
			target.Sources.Volume = presetName
		end

		if gain.Inserts then
			mergeInserts(target.Inserts, gain.Inserts, presetName, where)
		end

		if gain.Transition then
			local sources = busTransitionSources[target] or {}
			busTransitionSources[target] = sources

			for _, field in TRANSITION_FIELDS do
				local value = (gain.Transition :: any)[field]
				if value ~= nil then
					(target.BusTransition :: any)[field] = value
					sources[field] = presetName
				end
			end
		end
	end

	for _, layer in layers do
		for _, definition in expand(registry, layer) do
			table.insert(resolved.Layers, definition.Name)

			if definition.Buses then
				for bus, gain in definition.Buses do
					local target = resolved.Buses[bus]
					if not target then
						local known = table.clone(busNames)
						table.sort(known)
						error(
							string.format(
								"Preset '%s' sets bus '%s', which does not exist (buses: %s)",
								definition.Name,
								bus,
								table.concat(known, ", ")
							),
							0
						)
					end

					mergeGain(target, gain, definition.Name, string.format("bus '%s'", bus))
				end
			end

			if definition.Main then
				mergeGain(resolved.Main, definition.Main, definition.Name, "Main")
			end

			if definition.Sources then
				for id, gain in definition.Sources do
					local target = resolved.Sources[id] or newGain()
					resolved.Sources[id] = target
					mergeGain(target, gain, definition.Name, string.format("source '%s'", id))

					if gain.Name ~= nil then
						target.Name = gain.Name
						target.Sources.Name = definition.Name
					end
				end
			end

			local transition = definition.Transition
			if transition then
				for _, field in TRANSITION_FIELDS do
					local value = (transition :: any)[field]
					if value ~= nil then
						(resolved.LayerTransition :: any)[field] = value
						resolved.LayerTransitionSources[field] = definition.Name
					end
				end
			end
		end
	end

	-- Most specific first: bus, layer, global, default
	local function finish(gain: ResolvedGain?)
		local result: { [string]: any } = { Time = DEFAULT_TRANSITION_TIME }
		local sources: { [string]: TransitionSource } = {}
		local busSources = if gain then busTransitionSources[gain] or {} else {}

		for _, field in TRANSITION_FIELDS do
			local busValue = if gain then (gain.BusTransition :: any)[field] else nil
			local layerValue = (resolved.LayerTransition :: any)[field]
			local globalValue = (global :: any)[field]

			if busValue ~= nil then
				result[field] = busValue
				sources[field] = { Level = "Bus", Preset = busSources[field] }
			elseif layerValue ~= nil then
				result[field] = layerValue
				sources[field] = { Level = "Layer", Preset = resolved.LayerTransitionSources[field] }
			elseif globalValue ~= nil then
				result[field] = globalValue
				sources[field] = { Level = "Global" }
			elseif field == "Time" then
				sources[field] = { Level = "Default" }
			end
		end

		if gain then
			gain.Transition = result :: any
			gain.Sources.Transition = sources
		end

		return result :: any
	end

	resolved.Transition = finish(nil)
	for _, gain in resolved.Buses do
		finish(gain)
	end
	finish(resolved.Main)
	for _, gain in resolved.Sources do
		finish(gain)
	end

	return resolved
end

return resolve
