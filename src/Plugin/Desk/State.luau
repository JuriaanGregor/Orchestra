--!strict
--[[
	The desk's view of the running engine, as Fusion state.

	- The engine's state (buses, layers, the resolved mix) comes from the Studio bridge, refreshed when the bridge says
	  the mix changed.
	- Fader positions are read straight off the AudioFader instances every frame, so tweens show as they happen.
	- Bus and Main faders are edits to the preset that's playing (the device's active preset), through an edit
	  session. Nothing is stored: the edits last until the playtest stops.
	- A source ID (a tagged sound, see Orchestra.Sources) has one fader for all its streams. It's an edit to the playing
	  preset's Sources, like a bus fader, and reads back from the first stream's channel.
	- A fader is held when a later layer (an output profile or a snapshot) sets that volume: moving it in the playing
	  preset would change nothing you hear.
]]

local RunService = game:GetService("RunService")
local SoundService = game:GetService("SoundService")

local Fusion = require(script.Parent.Parent.DevPackages.Fusion)
local Dependencies = require(script.Parent.Parent.Dependencies)
local volume = Dependencies.volume
local ids = Dependencies.ids

local peek = Fusion.peek

type Scope = Fusion.Scope<typeof(Fusion)>

export type Bridge = {
	call: (self: any, command: string, ...any) -> any,
}

local MAIN = "Main"

-- Whether a value set by `source` overrides edits to `target`: `source` is merged after the last place `target` is
local function isHeld(layers: { string }, target: string?, source: string?): boolean
	if not target or not source or source == target then
		return false
	end

	local function lastIndex(name: string): number?
		for index = #layers, 1, -1 do
			if layers[index] == name then
				return index
			end
		end
		return nil
	end

	local targetIndex, sourceIndex = lastIndex(target), lastIndex(source)
	return targetIndex ~= nil and sourceIndex ~= nil and sourceIndex > targetIndex
end

local function State(scope: Scope, bridge: Bridge)
	local engine = scope:Value(nil :: any)
	-- The last thing the engine refused, shown in the panel for a few seconds
	local notice = scope:Value(nil :: string?)
	local noticeAt = 0
	local function complain(problem: any)
		local text = string.gsub(tostring(problem), "^EditSession:%w+ %- ", "")
		warn("Orchestra desk: " .. tostring(problem))
		notice:set(text)
		noticeAt = os.clock()
		local shownAt = noticeAt
		task.delay(6, function()
			if noticeAt == shownAt then
				notice:set(nil)
			end
		end)
	end

	-- Mute, solo and silence per bus, source ID and channel, and every channel's fader and output
	local desk = scope:Value({ Buses = {}, Channels = {}, Sources = {} } :: any)

	local function refresh()
		local ok, result = pcall(bridge.call, bridge, "GetState")
		if ok then
			engine:set(result)
		else
			complain(result)
		end
		local deskOk, deskState = pcall(bridge.call, bridge, "GetDesk")
		if deskOk then
			desk:set(deskState)
		end
	end

	local mixes = SoundService:WaitForChild("Mixes", 10)
	if not mixes then
		error("Orchestra isn't running in this playtest", 0)
	end

	refresh()
	local changed = mixes:WaitForChild("OrchestraBridgeChanged", 5) :: BindableEvent?
	if changed then
		table.insert(scope, changed.Event:Connect(refresh))
	end

	-- The bus names as one string, which only changes when the buses do: the strips are built from it, so a mix
	-- change (every fader move is one) doesn't rebuild them. A table would count as changed every time
	local busKey = scope:Computed(function(use): string
		local state = use(engine)
		return if state then table.concat(state.Buses, "\0") else ""
	end)
	local busNames = scope:Computed(function(use): { string }
		local key = use(busKey)
		return if key == "" then {} else string.split(key, "\0")
	end)

	-- The preset being edited: the playing device's active preset
	local target = scope:Computed(function(use)
		local state = use(engine)
		if not state or not state.Platform then
			return nil
		end
		local device = state.Devices[state.Platform]
		return device and device.Active
	end)

	-- Fader positions in dB, read every frame
	local faderValues: { [string]: Fusion.Value<number> } = {}
	local function faderInstance(key: string): AudioFader?
		if ids.isValid(key) then
			-- A source: its first stream's channel fader; every stream's fader is sent the same volume
			for _, channel in peek(desk).Channels do
				if channel.SourceId == key and channel.Fader then
					return channel.Fader
				end
			end
			return nil
		end
		local name = if key == MAIN then "Master" else "MixBus:" .. key
		return mixes:FindFirstChild(name) :: AudioFader?
	end

	-- A source's volume as the mix sets it (1 when it doesn't), for a source with no channel yet
	local function sourceVolume(key: string): number
		local state = peek(engine)
		local gain = state and state.Mix and state.Mix.Sources and state.Mix.Sources[key]
		return if gain then gain.Volume else 1
	end
	local function faderDecibels(key: string): Fusion.Value<number>
		local existing = faderValues[key]
		if existing then
			return existing
		end
		local value = scope:Value(-math.huge)
		faderValues[key] = value
		return value
	end

	-- Fader moves wait for the next frame, so a fast drag sends one edit per frame
	local pending: { [string]: number } = {}
	-- Source faders: stream → { bus, name, decibels }
	local pendingSources: { [Instance]: { Bus: string, Name: string, Decibels: number } } = {}
	-- Source fader positions in dB, by stream, read every frame once the source is a channel
	local sourceValues: { [Instance]: Fusion.Value<number> } = {}
	-- Insert property changes, one per target, insert and property, sent once per frame
	type PropMove = { Target: any, Id: string, Prop: string, Value: any }
	local pendingProps: { [string]: PropMove } = {}
	local function propKey(subject: any, id: string, prop: string): string
		local base = if typeof(subject) == "Instance" then subject:GetFullName() else "bus:" .. tostring(subject)
		return base .. "\0" .. id .. "\0" .. prop
	end

	local function ensureSession(): boolean
		local state = peek(engine)
		local editing = peek(target)
		if not editing then
			return false
		end
		if state and state.Session and state.Session.Target == editing then
			return true
		end
		local ok, problem = pcall(bridge.call, bridge, "BeginEdit", editing)
		if not ok then
			complain(problem)
		end
		return ok
	end

	table.insert(
		scope,
		RunService.Heartbeat:Connect(function()
			-- Send this frame's moves first, so reading the faders back doesn't jump to the old position
			if next(pending) and ensureSession() then
				for key, decibels in pending do
					local linear = math.clamp(volume.FromDecibels(decibels), 0, 3)
					local ok, problem = pcall(bridge.call, bridge, "SetVolume", key, linear)
					if not ok then
						complain(problem)
					end
				end
				table.clear(pending)
			end

			if next(pendingProps) then
				local needsSession = false
				for _, move in pendingProps do
					if typeof(move.Target) ~= "Instance" then
						needsSession = true
					end
				end
				local sessionOk = not needsSession or ensureSession()
				for _, move in pendingProps do
					local ok, problem
					if typeof(move.Target) == "Instance" then
						ok, problem = pcall(
							bridge.call,
							bridge,
							"SetChannelInsertProp",
							move.Target,
							move.Id,
							move.Prop,
							move.Value
						)
					elseif sessionOk then
						ok, problem =
							pcall(bridge.call, bridge, "SetInsertProp", move.Target, move.Id, move.Prop, move.Value)
					else
						ok, problem = false, "no edit session"
					end
					if not ok then
						complain(problem)
					end
				end
				table.clear(pendingProps)
			end

			for root, move in pendingSources do
				local linear = math.clamp(volume.FromDecibels(move.Decibels), 0, 3)
				local ok, problem = pcall(bridge.call, bridge, "SetChannelVolume", root, move.Bus, move.Name, linear)
				if not ok then
					complain(problem)
				end
			end
			table.clear(pendingSources)

			local channels = peek(desk).Channels
			for root, value in sourceValues do
				for _, channel in channels do
					if channel.Root == root and channel.Fader then
						value:set(volume.ToDecibels(channel.Fader.Volume))
						break
					end
				end
			end

			for key, value in faderValues do
				local fader = faderInstance(key)
				if fader then
					value:set(volume.ToDecibels(fader.Volume))
				elseif ids.isValid(key) and not pending[key] then
					value:set(volume.ToDecibels(sourceVolume(key)))
				end
			end
		end)
	)

	return {
		Engine = engine,
		BusNames = busNames,
		Target = target,
		Mixes = mixes,
		MainKey = MAIN,

		-- The AudioFader whose output a bus (or Main) meter reads: what the bus sends on to Main, or what leaves Master
		MeterSource = function(key: string): Instance?
			if key == MAIN then
				return mixes:FindFirstChild("Master")
			end
			return mixes:FindFirstChild("Mute:" .. key) or mixes:FindFirstChild("Trim:" .. key)
		end,

		FaderDecibels = faderDecibels,

		SetFader = function(key: string, decibels: number)
			pending[key] = decibels
			faderDecibels(key):set(decibels)
		end,

		-- The layer holding a bus's (or Main's) volume, or nil when the edit target owns it
		HeldBy = function(innerScope: Scope, key: string): Fusion.Computed<string?>
			return innerScope:Computed(function(use): string?
				local state = use(engine)
				if not state or not state.Mix then
					return nil
				end
				local gain = if key == MAIN
					then state.Mix.Main
					elseif ids.isValid(key) then (state.Mix.Sources or {})[key]
					else state.Mix.Buses[key]
				local source = gain and gain.Sources and gain.Sources.Volume
				if isHeld(state.Mix.Layers, use(target), source) then
					return source
				end
				return nil
			end)
		end,

		Desk = desk,
		-- The last thing the engine refused, for a few seconds
		Notice = notice,

		-- A source's fader in dB: unity until the source is a channel, then its channel fader
		SourceDecibels = function(root: Instance): Fusion.Value<number>
			local existing = sourceValues[root]
			if existing then
				return existing
			end
			local value = scope:Value(0)
			sourceValues[root] = value
			return value
		end,

		-- Moves a source's fader; the source becomes a channel on its first move
		SetSourceFader = function(root: Instance, bus: string, name: string, decibels: number)
			pendingSources[root] = { Bus = bus, Name = name, Decibels = decibels }
			local value = sourceValues[root]
			if value then
				value:set(decibels)
			end
		end,

		-- Mutes or solos a bus, Main, or a source (adopting it); flips what the desk shows now
		ToggleMute = function(subject: any, bus: string?, name: string?)
			local muted = false
			local state = peek(desk)
			if typeof(subject) == "Instance" then
				for _, channel in state.Channels do
					if channel.Root == subject then
						muted = channel.Muted
					end
				end
			else
				local entry = if ids.isValid(subject) then (state.Sources or {})[subject] else state.Buses[subject]
				muted = entry ~= nil and entry.Muted
			end
			local ok, problem = pcall(bridge.call, bridge, "SetMuted", subject, not muted, bus, name)
			if not ok then
				complain(problem)
			end
			refresh()
		end,

		ToggleSolo = function(subject: any, bus: string?, name: string?)
			local soloed = false
			local state = peek(desk)
			if typeof(subject) == "Instance" then
				for _, channel in state.Channels do
					if channel.Root == subject then
						soloed = channel.Soloed
					end
				end
			else
				local entry = if ids.isValid(subject) then (state.Sources or {})[subject] else state.Buses[subject]
				soloed = entry ~= nil and entry.Soloed
			end
			local ok, problem = pcall(bridge.call, bridge, "SetSoloed", subject, not soloed, bus, name)
			if not ok then
				complain(problem)
			end
			refresh()
		end,

		-- A bus's (or Main's) or a source's mute, solo and solo-mute, as the desk shows them
		Flags = function(
			innerScope: Scope,
			subject: any
		): Fusion.Computed<{ Muted: boolean, Soloed: boolean, SoloMuted: boolean }>
			return innerScope:Computed(function(use)
				local state = use(desk)
				if typeof(subject) == "Instance" then
					for _, channel in state.Channels do
						if channel.Root == subject then
							return {
								Muted = channel.Muted,
								Soloed = channel.Soloed,
								SoloMuted = channel.Silent and not channel.Muted,
							}
						end
					end
					return { Muted = false, Soloed = false, SoloMuted = false }
				end
				local entry = if ids.isValid(subject) then (state.Sources or {})[subject] else state.Buses[subject]
				if not entry then
					return { Muted = false, Soloed = false, SoloMuted = false }
				end
				return { Muted = entry.Muted, Soloed = entry.Soloed, SoloMuted = entry.Silent and not entry.Muted }
			end)
		end,

		-- Where a source's meter reads: its channel's output once adopted, else the stream itself
		SourceTap = function(innerScope: Scope, root: Instance): Fusion.Computed<Instance>
			return innerScope:Computed(function(use): Instance
				for _, channel in use(desk).Channels do
					if channel.Root == root and channel.Out then
						return channel.Out
					end
				end
				return root
			end)
		end,

		-- The live streams of a source ID: each with its instance, stream ID, 2D or 3D, emitters, channel outputs, bus and
		-- the listener that hears it. Read from the engine when called
		Streams = function(id: string): { any }
			local ok, result = pcall(bridge.call, bridge, "GetStreams", id)
			return if ok then result else {}
		end,

		-- The inserts on a bus, "Main", a source ID, or a source's stream, in chain order: { Id, Effect, Instance, AddedBy }
		InsertsOf = function(innerScope: Scope, subject: any): Fusion.Computed<{ any }>
			return innerScope:Computed(function(use): { any }
				if typeof(subject) == "Instance" then
					for _, channel in use(desk).Channels do
						if channel.Root == subject then
							return channel.Inserts
						end
					end
					return {}
				end
				local state = use(engine)
				if not state or not state.Mix then
					return {}
				end
				local isSource = ids.isValid(subject)
				local gain = if subject == MAIN
					then state.Mix.Main
					elseif isSource then (state.Mix.Sources or {})[subject]
					else state.Mix.Buses[subject]
				local folder = if isSource then nil else mixes:FindFirstChild("Inserts:" .. subject)
				-- A source's inserts are on every stream's channel: the controls read the first stream's
				local firstCopy: { [string]: Instance } = {}
				if isSource then
					for _, channel in use(desk).Channels do
						if channel.SourceId == subject then
							for _, insert in channel.Inserts do
								firstCopy[insert.Id] = insert.Instance
							end
							break
						end
					end
				end
				local layers = state.Mix.Layers
				local editing = use(target)
				local list = {}
				for _, insert in if gain then gain.Inserts else {} do
					-- Held: a later layer than the one being edited added the insert, or sets a property
					local heldProps = {}
					for prop, source in insert.Sources or {} do
						if isHeld(layers, editing, source) then
							heldProps[prop] = source
						end
					end
					table.insert(list, {
						Id = insert.Id,
						Effect = insert.Effect,
						Instance = if isSource
							then firstCopy[insert.Id]
							else folder and folder:FindFirstChild(insert.Id),
						AddedBy = insert.AddedBy,
						HeldBy = if isHeld(layers, editing, insert.AddedBy) then insert.AddedBy else nil,
						HeldProps = heldProps,
					})
				end
				return list
			end)
		end,

		-- Sets an insert property; the change goes out on the next frame
		SetInsertProp = function(subject: any, id: string, prop: string, value: any)
			pendingProps[propKey(subject, id, prop)] = { Target = subject, Id = id, Prop = prop, Value = value }
		end,

		-- Adds an effect or transform at the end of a target's inserts, named after it (Equalizer, Equalizer2, ...).
		-- A source becomes a channel first
		AddInsert = function(subject: any, effect: string, existing: { string }, bus: string?, name: string?): string?
			local id = effect
			local count = 1
			while table.find(existing, id) do
				count += 1
				id = effect .. count
			end
			local ok, problem
			if typeof(subject) == "Instance" then
				ok, problem = pcall(bridge.call, bridge, "AddChannelInsert", subject, bus, name, id, effect)
			elseif ensureSession() then
				ok, problem = pcall(bridge.call, bridge, "AddInsert", subject, id, effect)
			else
				ok, problem = false, "no edit session"
			end
			if not ok then
				complain(problem)
				return nil
			end
			refresh()
			return id
		end,

		RemoveInsert = function(subject: any, id: string)
			local ok, problem
			if typeof(subject) == "Instance" then
				ok, problem = pcall(bridge.call, bridge, "RemoveChannelInsert", subject, id)
			elseif ensureSession() then
				ok, problem = pcall(bridge.call, bridge, "RemoveInsert", subject, id)
			else
				ok, problem = false, "no edit session"
			end
			if not ok then
				complain(problem)
			end
			refresh()
		end,

		-- An AudioPlayer's playlist, through the engine (it moves playlists on as players end): on every player given
		SetPlaylist = function(players: { AudioPlayer }, assets: { string }, mode: string)
			for _, player in players do
				local ok, problem = pcall(bridge.call, bridge, "SetPlaylist", player, assets, mode)
				if not ok then
					complain(problem)
					return
				end
			end
		end,
		ClearPlaylist = function(players: { AudioPlayer })
			for _, player in players do
				pcall(bridge.call, bridge, "ClearPlaylist", player)
			end
		end,
		NextAsset = function(players: { AudioPlayer })
			for _, player in players do
				pcall(bridge.call, bridge, "NextAsset", player)
			end
		end,
		Complain = complain,

		Refresh = refresh,
	}
end

export type State = typeof(State(nil :: any, nil :: any))

return State
