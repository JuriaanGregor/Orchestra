--!strict
--[[
	The Studio bridge: how the Orchestra plugin reaches the running engine during a playtest.

	A plugin runs in its own script context, so requiring Orchestra there gives it a separate copy with its own state.
	Instead, in Studio, Orchestra:Start creates two instances in SoundService.Mixes:

	- `OrchestraBridge` (BindableFunction): `Invoke(command, ...)` returns `{ Ok = true, Result = ... }` or
	  `{ Ok = false, Error = message }`
	- `OrchestraBridgeChanged` (BindableEvent): fires when the mix changes, with no arguments; call `GetState`

	Bindables copy tables and can't carry Orchestra's Enums items (they're cyclic tables), so everything crossing the
	bridge is plain data: effects and transforms go by name (`"Equalizer"`, `"Limiter"`). Roblox EnumItems,
	numbers, strings and booleans pass as they are.

	Commands:
	- GetState()
	- GetSources(bus): the streams feeding a bus, see Orchestra:GetSources, each with its source ID and stream if tagged
	- GetStreams(id): the live streams of a source, with their emitters, channels and the listener that hears them
	- GetSourceIds(): the source IDs that have live streams
	- SetPlaylist(player, assets, mode?), ClearPlaylist(player), NextAsset(player): an AudioPlayer's playlist, see
	  Orchestra.Playlists; live only
	- GetDesk(): mute, solo and silence per bus and channel, and every channel's fader and output
	- Adopt(root, bus, name?), SetChannelVolume(root, bus, name, volume): a source's stream is adopted as a channel on
	  its first use
	- SetMuted(target, on, bus?, name?), SetSoloed(target, on, bus?, name?): target is a bus, "Main" or a stream
	- AddChannelInsert(root, bus, name, id, effectName, after?), SetChannelInsertProp(root, id, prop, value),
	  RemoveChannelInsert(root, id): a channel's own inserts; live only
	- SetPlatform(platform), SetOutputProfile(name?), SetDevicePreset(device, name?)
	- Push(name, priority?), Pop(name): Pop only pops what the bridge pushed
	- GetDefinition(name)
	- BeginEdit(target), EndEdit()
	- SetVolume(chain, volume), SetTransition(chain?, field, value), SetInsertProp(chain, id, prop, value),
	  AddInsert(chain, id, effectName, after?), RemoveInsert(chain, id): a chain is a bus, "Main" or a source ID
	- SetSourceName(id, name?)
	- Store(), StoreAs(name, options?), Recall()
]]

local SoundService = game:GetService("SoundService")

local Dependencies = require("../Dependencies")
local Trove = Dependencies.Trove

local Enums = require("../Enums")
local trace = require("../Channels/trace")

local BRIDGE_NAME = "OrchestraBridge"
local CHANGED_NAME = "OrchestraBridgeChanged"
local DEVICES = { "Mobile", "Desktop", "Console" }

---------------------------------------------------------------------
-- Plain data

-- An instance's names from below `game` down, for finding the same module in another DataModel. A list, not
-- GetFullName: names can contain dots
local function pathOf(instance: Instance?): { string }?
	if not instance then
		return nil
	end

	local path = {}
	local current: Instance? = instance
	while current and current ~= game do
		table.insert(path, 1, current.Name)
		current = current.Parent
	end

	return if current == game then path else nil
end

local function effectName(effect: any): string
	return effect.Name
end

local function effectFromName(name: any): any
	if typeof(name) ~= "string" then
		error(string.format("Expected an effect or transform name, got a %s", typeof(name)), 0)
	end

	for _, list in { Enums.Effect, Enums.Transform } do
		for _, item in list:GetEnumItems() do
			if item.Name == name then
				return item
			end
		end
	end

	error(string.format("Unknown effect or transform '%s'", name), 0)
end

local function plainGain(gain: any): any
	if not gain then
		return nil
	end

	local copy = table.clone(gain)
	if gain.Transition then
		copy.Transition = table.clone(gain.Transition)
	end

	if gain.Inserts then
		local inserts = {}
		for _, entry in gain.Inserts do
			local entryCopy = table.clone(entry)
			if entry.Effect then
				entryCopy.Effect = effectName(entry.Effect)
			end
			if entry.Props then
				entryCopy.Props = table.clone(entry.Props)
			end
			table.insert(inserts, entryCopy)
		end
		copy.Inserts = inserts
	end

	return copy
end

-- A preset definition with effects by name
local function plainDefinition(definition: any): any
	if not definition then
		return nil
	end

	local copy = table.clone(definition)
	if definition.Transition then
		copy.Transition = table.clone(definition.Transition)
	end
	copy.Main = plainGain(definition.Main)

	if definition.Buses then
		local buses = {}
		for bus, gain in definition.Buses do
			buses[bus] = plainGain(gain)
		end
		copy.Buses = buses
	end

	if definition.Sources then
		local sources = {}
		for id, gain in definition.Sources do
			sources[id] = plainGain(gain)
		end
		copy.Sources = sources
	end

	return copy
end

-- A resolved mix (from Presets:GetResolved, already a copy) with effects by name
local function plainResolved(resolved: any): any
	if not resolved then
		return nil
	end

	local function gain(resolvedGain: any)
		for _, insert in resolvedGain.Inserts do
			insert.Effect = effectName(insert.Effect)
		end
		return resolvedGain
	end

	for _, resolvedGain in resolved.Buses do
		gain(resolvedGain)
	end
	gain(resolved.Main)
	for _, resolvedGain in resolved.Sources do
		gain(resolvedGain)
	end

	return resolved
end

-- Transition values may come over as names: "Quad" for EasingStyle, "InOut" for EasingDirection
local function transitionValue(field: string, value: any): any
	if typeof(value) ~= "string" then
		return value
	end

	local enum: any = if field == "EasingStyle"
		then Enum.EasingStyle
		elseif field == "EasingDirection" then Enum.EasingDirection
		else nil

	if not enum then
		return value
	end

	for _, item: EnumItem in enum:GetEnumItems() do
		if item.Name == value then
			return item
		end
	end

	error(string.format("Unknown %s '%s'", field, value), 0)
end

---------------------------------------------------------------------
local Bridge = {}
Bridge.__index = Bridge

function Bridge.new(engine: any)
	local self = setmetatable({}, Bridge)
	self._trove = Trove.new()
	self._engine = engine
	-- Snapshot handles the bridge pushed, by name
	self._handles = {} :: { [string]: { any } }

	local parent = SoundService:FindFirstChild("Mixes") or error("Bridge.new - SoundService is missing Mixes")

	local changed = self._trove:Add(Instance.new("BindableEvent"))
	changed.Name = CHANGED_NAME
	changed.Parent = parent

	local bridge = self._trove:Add(Instance.new("BindableFunction"))
	bridge.Name = BRIDGE_NAME
	bridge.OnInvoke = function(command: any, ...: any)
		return self:_invoke(command, ...)
	end
	bridge.Parent = parent

	self._trove:Connect(engine.Presets.Changed, function()
		changed:Fire()
	end)
	self._trove:Connect(engine.Channels.Changed, function()
		changed:Fire()
	end)

	return self
end

function Bridge:_invoke(command: any, ...: any)
	local handler = if typeof(command) == "string" then (Bridge :: any)["_" .. command] else nil
	if typeof(handler) ~= "function" or command == "invoke" then
		return { Ok = false, Error = string.format("Unknown bridge command '%s'", tostring(command)) }
	end

	local ok, result = pcall(handler, self, ...)
	if not ok then
		-- Errors raised for the caller point at the bridge's line; the plugin only needs the message
		local message = string.gsub(tostring(result), "^[%w%._]+:%d+: ", "")
		return { Ok = false, Error = message }
	end

	return { Ok = true, Result = result }
end

function Bridge:_session(): any
	local session = self._engine.Presets:GetEditSession()
	if not session then
		error("No edit session; call BeginEdit first", 0)
	end
	return session
end

function Bridge:_GetState()
	local engine = self._engine
	local presets = engine.Presets

	local devices = {}
	for _, device in DEVICES do
		devices[device] = {
			Active = presets:GetDevicePreset(device),
			Presets = presets:GetDevicePresets(device),
		}
	end

	local list = {}
	for name in presets._registry do
		local source = presets:GetSource(name)
		table.insert(list, {
			Name = name,
			-- The ModuleScript it was registered from, as names from below `game`; nil for an inline preset
			Source = pathOf(source),
			Definition = plainDefinition(presets:GetDefinition(name)),
		})
	end
	table.sort(list, function(a, b)
		return a.Name < b.Name
	end)

	local devicesSource = presets:GetDevicesSource()
	local session = presets:GetEditSession()

	return {
		Version = engine.VERSION,
		Platform = presets.Platform,
		OutputProfile = presets.OutputProfile,
		Layers = presets:GetLayers(),
		Snapshots = presets:GetSnapshots(),
		Buses = engine:GetBusNames(),
		Devices = devices,
		DevicesSource = pathOf(devicesSource),
		Presets = list,
		Mix = plainResolved(presets:GetResolved()),
		Session = if session then { Target = session.Target, Dirty = session.Dirty } else nil,
	}
end

-- The sources feeding a bus, for the desk's Inputs view. Root and emitters pass as instance references, so the
-- plugin can meter and adopt them
function Bridge:_GetSources(bus: any)
	local sources = {}
	for _, source in self._engine:GetSources(bus) do
		local root = source.Root
		local asset = nil
		if root:IsA("AudioPlayer") then
			asset = (root :: AudioPlayer).Asset
		end
		local channel = self._engine.Channels:Get(root)

		-- Its source ID: the stream's own, or else an emitter's it reaches
		local ids = self._engine.Sources
		local tagged: Instance? = if ids:GetId(root) then root else nil
		if not tagged then
			for _, emitter in source.Emitters do
				if ids:GetId(emitter) then
					tagged = emitter
					break
				end
			end
		end

		table.insert(sources, {
			Root = root,
			SourceId = tagged and ids:GetId(tagged),
			StreamId = tagged and ids:GetStreamId(tagged),
			-- The tagged instance: the stream, or its emitter
			Tagged = tagged,
			Name = source.Name,
			Kind = source.Kind,
			Space = source.Space,
			Emitters = source.Emitters,
			Asset = asset,
			Path = root:GetFullName(),
			-- Set once the source is a channel: its fader, and where its signal leaves (for the meter)
			Adopted = channel ~= nil,
			Channels = channel and channel.Channels,
			Fader = channel and channel.Fader.Instance,
			Out = channel and channel.Out,
		})
	end
	return sources
end

-- The live streams of source `id`, for the desk's Streams list. Instances pass as references: the plugin reads their
-- positions and audibility itself
local function audioPlayer(player: any): AudioPlayer
	if typeof(player) ~= "Instance" or not player:IsA("AudioPlayer") then
		error("Expected an AudioPlayer", 0)
	end
	return player
end

function Bridge:_SetPlaylist(player: any, assets: any, mode: any)
	self._engine.Playlists:Set(audioPlayer(player), assets, mode)
end

function Bridge:_ClearPlaylist(player: any)
	self._engine.Playlists:Clear(audioPlayer(player))
end

function Bridge:_NextAsset(player: any)
	self._engine.Playlists:Next(audioPlayer(player))
end

function Bridge:_GetSourceIds()
	return self._engine.Sources:GetIds()
end

function Bridge:_GetStreams(id: any)
	local engine = self._engine
	local streams = {}
	for _, instance in engine.Sources:GetInstances(id) do
		local emitters = if instance:IsA("AudioEmitter") then { instance } else trace.emittersOf(instance)

		local outs = {}
		local bus: string? = nil
		for _, channel in engine.Channels._streamChannels[instance] or {} do
			table.insert(outs, channel.Out)
			bus = bus or channel.Bus
		end
		if not bus and #emitters > 0 then
			bus = emitters[1].AudioInteractionGroup
		end
		local listener = bus and engine._listeners[bus]

		table.insert(streams, {
			Instance = instance,
			StreamId = engine.Sources:GetStreamId(instance),
			Space = if #emitters > 0 then "3D" else "2D",
			Emitters = emitters,
			-- Where its channels' signal leaves, for metering; empty until it's a channel
			Outs = outs,
			Bus = bus,
			Listener = listener and listener.Instance,
		})
	end
	return streams
end

-- A source's channel, adopting the source on its first use: a fader move, a mute or solo, or an insert
function Bridge:_channel(root: any, bus: any, name: any): any
	if typeof(root) ~= "Instance" then
		error("Expected a source's stream (an Instance)", 0)
	end
	local channels = self._engine.Channels
	return channels:Get(root) or channels:Adopt(root, { Bus = bus, Name = name })
end

function Bridge:_Adopt(root: any, bus: any, name: any)
	self:_channel(root, bus, name)
	return true
end

function Bridge:_SetChannelVolume(root: any, bus: any, name: any, linear: any)
	local channel = self:_channel(root, bus, name)
	channel.Fader:Set(math.clamp(linear, 0, 3))
end

-- `target` is a bus name, "Main", or a source's stream; a stream is adopted first
function Bridge:_SetMuted(target: any, muted: any, bus: any, name: any)
	if typeof(target) == "Instance" then
		self:_channel(target, bus, name)
	end
	self._engine:SetMuted(target, muted == true)
end

function Bridge:_SetSoloed(target: any, soloed: any, bus: any, name: any)
	if typeof(target) == "Instance" then
		self:_channel(target, bus, name)
	end
	self._engine:SetSoloed(target, soloed == true)
end

-- A channel's insert by Id
local function findInsert(channel: any, id: any): any
	for _, insert in channel.Inserts:GetInserts() do
		if insert.Instance.Name == id then
			return insert
		end
	end
	error(string.format("Channel %s has no insert '%s'", channel.Name, tostring(id)), 0)
end

-- Adds an effect or transform to a source's channel (adopting the source first), after the insert `after` or at the end
function Bridge:_AddChannelInsert(root: any, bus: any, name: any, id: any, effect: any, after: any)
	local channel = self:_channel(root, bus, name)
	if typeof(id) ~= "string" or id == "" then
		error("An insert needs an Id", 0)
	end
	for _, insert in channel.Inserts:GetInserts() do
		if insert.Instance.Name == id then
			error(string.format("Channel %s already has an insert '%s'", channel.Name, id), 0)
		end
	end

	local item = effectFromName(effect)
	local factory = if Enums.Effect:BelongsTo(item) then self._engine.Effects else self._engine.Transforms
	local component = factory.new(item, channel.Inserts.Instance, { Name = id })

	local index = nil
	if after then
		for position, insert in channel.Inserts:GetInserts() do
			if insert.Instance.Name == after then
				index = position + 1
			end
		end
	end
	channel.Inserts:Add(component, index)
	self._engine.Channels._changedEvent:Fire()
end

function Bridge:_SetChannelInsertProp(root: any, id: any, prop: any, value: any)
	local channel = self._engine.Channels:Get(root) or error("Not a channel", 0)
	local insert = findInsert(channel, id)
	local instance = insert.Instance
	local ok, problem = pcall(function()
		if prop == "Bypass" and insert.SetBypass then
			insert:SetBypass(value)
		else
			(instance :: any)[prop] = value
		end
	end)
	if not ok then
		error(string.format("Can't set %s.%s: %s", instance.ClassName, tostring(prop), tostring(problem)), 0)
	end
end

function Bridge:_RemoveChannelInsert(root: any, id: any)
	local channel = self._engine.Channels:Get(root) or error("Not a channel", 0)
	local insert = findInsert(channel, id)
	channel.Inserts:Remove(insert)
	insert:Destroy()
	self._engine.Channels._changedEvent:Fire()
end

function Bridge:_GetDesk()
	return self._engine.Channels:GetState()
end

function Bridge:_SetPlatform(platform: any)
	self._engine.Presets:SetPlatform(platform)
end

function Bridge:_SetOutputProfile(name: any)
	self._engine.Presets:SetOutputProfile(name)
end

function Bridge:_SetDevicePreset(device: any, name: any)
	self._engine.Presets:SetDevicePreset(device, name)
end

function Bridge:_Push(name: any, priority: any)
	local handle = self._engine.Presets:Push(name, { Priority = priority })
	local handles = self._handles[name] or {}
	self._handles[name] = handles
	table.insert(handles, handle)
end

function Bridge:_Pop(name: any)
	local handles = self._handles[name]
	if not handles then
		error(string.format("The bridge didn't push '%s'", tostring(name)), 0)
	end

	self._handles[name] = nil
	for _, handle in handles do
		handle:Pop()
	end
end

function Bridge:_GetDefinition(name: any)
	return plainDefinition(self._engine.Presets:GetDefinition(name))
end

-- Opens a session on `target`, ending (and recalling) one that's open
function Bridge:_BeginEdit(target: any)
	local presets = self._engine.Presets
	local current = presets:GetEditSession()
	if current then
		current:End()
	end

	presets:Edit(target)
end

function Bridge:_EndEdit()
	local session = self._engine.Presets:GetEditSession()
	if session then
		session:End()
	end
end

function Bridge:_SetVolume(chain: any, volume: any)
	self:_session():SetVolume(chain, volume)
end

function Bridge:_SetSourceName(id: any, name: any)
	self:_session():SetSourceName(id, name)
end

function Bridge:_SetTransition(chain: any, field: any, value: any)
	self:_session():SetTransition(chain, field, transitionValue(field, value))
end

function Bridge:_SetInsertProp(chain: any, id: any, prop: any, value: any)
	self:_session():SetInsertProp(chain, id, prop, value)
end

function Bridge:_AddInsert(chain: any, id: any, effect: any, after: any)
	self:_session():AddInsert(chain, id, effectFromName(effect), after)
end

function Bridge:_RemoveInsert(chain: any, id: any)
	self:_session():RemoveInsert(chain, id)
end

function Bridge:_Store()
	return plainDefinition(self:_session():Store())
end

function Bridge:_StoreAs(name: any, options: any)
	return plainDefinition(self:_session():StoreAs(name, options))
end

function Bridge:_Recall()
	self:_session():Recall()
end

function Bridge:Destroy()
	self._trove:Destroy()
end

return Bridge
