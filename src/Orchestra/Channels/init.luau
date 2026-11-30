--!strict

-- Roblox Services
local SoundService = game:GetService("SoundService")

-- Import > Packages
local Dependencies = require("./Dependencies")
local t = Dependencies.t
local Trove = Dependencies.Trove

-- Import > Package
local Channel = require("./Components/Channel")
local trace = require("@self/trace")
local ids = require("./Sources/ids")

-- How long a mute or unmute takes, so it doesn't click
local MUTE_TIME = 0.03

local MAIN = "Main"

-- How often, and how far apart, a stream whose bus can't be found yet is tried again: the game may wire it a moment
-- after it appears
local RETRIES = 30
local RETRY_INTERVAL = 0.1

-- Each source channel's key for the chain state Presets keeps
local nextKey = 0

-- A bus name, "Main", a source ID (every stream of that source), or a channel's root
export type Target = string | Instance

--[=[
	@class Channels
	@tag Engine

	The desk side of the mix: sources made into channels, and mute and solo. Reached through `Orchestra.Channels`;
	[Orchestra:AdoptSource], [Orchestra:SetMuted] and [Orchestra:SetSoloed] are the short ways in.

	Mute and solo are live controls, like a desk's mute and solo keys: presets never set them and Store never writes
	them.

	- **Mute** a bus (or `"Main"`) or a channel: it goes quiet.
	- **Solo** a bus: that bus plays and every other bus goes quiet.
	- **Solo** a channel: its bus plays, the other buses go quiet, and the other channels on that bus go quiet. The bus's
	  other sources are adopted first, so they have a mute stage.
	- Several solos add up. Mute and solo-mute are kept apart, so clearing a solo brings back exactly what was muted.

	A target is a bus name, `"Main"`, a source ID (every stream of that source, now and later), or a channel's root
	(its `Root`). Muting or soloing a source ID adopts its streams, and streams that appear later follow it.

	**Source channels.** A tagged sound (see [Sources]) whose source ID the mix sets is adopted by itself when it
	appears, and its channel plays that source's mix, see [Presets]. Every tagged instance is one of the source's
	**streams**: a tagged player (AudioPlayer, mic, TTS) is adopted as itself, a tagged emitter as each player feeding
	it that has no source ID of its own. Its bus is found by following its wires, so a stream the game wires a moment
	later is picked up then. When the stream goes, its channel goes; if the source leaves the mix, its channels go back
	to how the game made them.

	A channel's root leaving the game removes the channel, source or not.
]=]

--[=[
	@prop Changed RBXScriptSignal
	@within Channels
	@readonly

	Fires when a channel is adopted or a mute or solo changes.
]=]

local Channels = {}
Channels.__index = Channels

function Channels.new(engine: any)
	local self = setmetatable({}, Channels)
	self._engine = engine
	self._trove = Trove.new()
	self._channels = {} :: { [Instance]: any }
	self._order = {} :: { any }
	self._muted = {} :: { [Target]: boolean }
	self._soloed = {} :: { [Target]: boolean }
	-- Per channel stream, what removes the channel when the stream leaves the game
	self._rootConnections = {} :: { [Instance]: RBXScriptConnection }
	-- The channels made for each stream of a source (a tagged emitter can stand for several players)
	self._streamChannels = {} :: { [Instance]: { any } }
	-- Streams waiting for their bus to be found
	self._pending = {} :: { [Instance]: boolean }

	local changed = self._trove:Add(Instance.new("BindableEvent"))
	self._changedEvent = changed
	self.Changed = changed.Event

	return self
end

function Channels:_folder(): Instance
	local mixes = SoundService:FindFirstChild("Mixes") or error("Orchestra:Start first", 0)
	local folder = mixes:FindFirstChild("Channels")
	if not folder then
		folder = Instance.new("Folder")
		folder.Name = "Channels"
		folder.Parent = mixes
	end
	return folder :: Instance
end

local tAdopt = t.tuple(
	t.Instance,
	t.strictInterface({
		Bus = t.string,
		Name = t.optional(t.string),
		Channels = t.optional(t.literal("Mono", "Stereo")),
	})
)

--[=[
	@within Channels
	Makes a source a channel: an insert chain, a fader and a mute stage spliced in right after its stream (see
	[Channel]). Adopting a source that's already a channel returns that channel.

	@param root Instance -- The source's stream, from [Orchestra:GetSources]
	@param props { Bus: string, Name: string?, Channels: ("Mono" | "Stereo")? }
	@return Channel
]=]
function Channels:Adopt(root: Instance, props: { Bus: string, Name: string?, Channels: ("Mono" | "Stereo")? })
	assert(tAdopt(root, props))

	local existing = self._channels[root]
	if existing then
		return existing
	end

	if not self._engine.Inserts[props.Bus] then
		error(string.format("Channels:Adopt - Mix bus does not exist: %s", props.Bus), 2)
	end

	local name = props.Name or root.Name
	local channel = Channel.new(root, self:_folder(), {
		Name = name,
		Bus = props.Bus,
		Channels = props.Channels,
	})

	self._channels[root] = channel
	table.insert(self._order, channel)
	self._trove:Add(channel)

	self._rootConnections[root] = root.AncestryChanged:Connect(function()
		if not root:IsDescendantOf(game) then
			self:_remove(root)
		end
	end)

	-- The channel may need muting straight away, under someone else's solo
	self:_applyMutes()
	self._changedEvent:Fire()

	return channel
end

--[=[
	@within Channels
	Returns the channel made from `root`, if it was adopted.

	@param root Instance
	@return Channel?
]=]
function Channels:Get(root: Instance)
	return self._channels[root]
end

--[=[
	@within Channels
	Returns every channel, in the order they were adopted.

	@return { Channel }
]=]
function Channels:GetAll(): { any }
	return table.clone(self._order)
end

function Channels:_assertTarget(target: Target, context: string)
	if typeof(target) == "Instance" then
		if not self._channels[target] then
			error(string.format("%s - Not a channel: %s; adopt the source first", context, target:GetFullName()), 3)
		end
	elseif target ~= MAIN and not self._engine.Mixes[target] and not ids.isValid(target) then
		error(string.format("%s - Mix bus does not exist: %s", context, tostring(target)), 3)
	end
end

--[=[
	@within Channels
	Mutes or unmutes a bus, `"Main"`, or a channel.

	@param target string | Instance -- A bus name, "Main", or a channel's stream
	@param muted boolean
]=]
function Channels:SetMuted(target: Target, muted: boolean)
	self:_assertTarget(target, "Channels:SetMuted")
	if muted and typeof(target) == "string" and ids.isValid(target) then
		self:_adoptSource(target)
	end
	self._muted[target] = if muted then true else nil
	self:_applyMutes()
	self._changedEvent:Fire()
end

--[=[
	@within Channels
	Solos or unsolos a bus or a channel. Soloing a channel adopts the other sources on its bus, so they can be muted.

	@param target string | Instance -- A bus name or a channel's stream
	@param soloed boolean
]=]
function Channels:SetSoloed(target: Target, soloed: boolean)
	if target == MAIN then
		error("Channels:SetSoloed - Main can't be soloed", 2)
	end
	self:_assertTarget(target, "Channels:SetSoloed")

	-- The other sources on the soloed channel's bus become channels, so they can go quiet
	local buses: { [string]: boolean } = {}
	if soloed and typeof(target) == "Instance" then
		buses[self._channels[target].Bus] = true
	elseif soloed and ids.isValid(target) then
		for _, channel in self:_adoptSource(target) do
			buses[channel.Bus] = true
		end
	end
	for bus in buses do
		for _, source in self._engine:GetSources(bus) do
			self:Adopt(source.Root, { Bus = bus, Name = source.Name })
		end
	end

	self._soloed[target] = if soloed then true else nil
	self:_applyMutes()
	self._changedEvent:Fire()
end

function Channels:IsMuted(target: Target): boolean
	return self._muted[target] == true
end

function Channels:IsSoloed(target: Target): boolean
	return self._soloed[target] == true
end

-- Whether a channel is soloed: by its own solo, or its source's
function Channels:_isSoloedChannel(channel: any): boolean
	return self._soloed[channel.Root] == true or (channel.SourceId ~= nil and self._soloed[channel.SourceId] == true)
end

-- Whether any channel on `bus` is soloed
function Channels:_busHasSoloedChannel(bus: string): boolean
	for _, channel in self._order do
		if channel.Bus == bus and self:_isSoloedChannel(channel) then
			return true
		end
	end
	return false
end

-- The channels of every stream of source `id`
function Channels:_channelsOf(id: string): { any }
	local list = {}
	for _, channel in self._order do
		if channel.SourceId == id then
			table.insert(list, channel)
		end
	end
	return list
end

--[=[
	@within Channels
	Whether a target is quiet because something else is soloed (its own mute aside).

	@param target string | Instance
	@return boolean
]=]
function Channels:IsSoloMuted(target: Target): boolean
	if next(self._soloed) == nil or target == MAIN then
		return false
	end

	if typeof(target) == "string" then
		if ids.isValid(target) then
			-- A source is solo-muted when every one of its channels is
			local channels = self:_channelsOf(target)
			for _, channel in channels do
				if not self:IsSoloMuted(channel.Root) then
					return false
				end
			end
			return #channels > 0
		end
		return not (self._soloed[target] or self:_busHasSoloedChannel(target))
	end

	local channel = self._channels[target]
	if not channel then
		return false
	end
	-- Only on a bus that plays under the solo; on a quiet bus the bus mute covers it
	if self:IsSoloMuted(channel.Bus) then
		return false
	end
	return self:_busHasSoloedChannel(channel.Bus) == true and not self:_isSoloedChannel(channel)
end

--[=[
	@within Channels
	Whether a target is quiet now: muted, or solo-muted.

	@param target string | Instance
	@return boolean
]=]
function Channels:IsSilent(target: Target): boolean
	if typeof(target) == "Instance" then
		local channel = self._channels[target]
		if channel and channel.SourceId and self._muted[channel.SourceId] then
			return true
		end
	end
	return self:IsMuted(target) or self:IsSoloMuted(target)
end

-- Sends every mute stage to 0 or 1
function Channels:_applyMutes()
	local engine = self._engine
	local tween = TweenInfo.new(MUTE_TIME, Enum.EasingStyle.Linear)

	local function send(fader: any, silent: boolean)
		if fader then
			fader:Tween(if silent then 0 else 1, tween)
		end
	end

	for bus, fader in engine.MuteFaders do
		send(fader, self:IsSilent(bus))
	end
	send(engine.MainMute, self:IsSilent(MAIN))

	for root, channel in self._channels do
		send(channel.Mute, self:IsSilent(root))
	end
end

--[=[
	@within Channels
	The desk's state as plain data: per bus (and Main) and per channel, whether it's muted, soloed and silent.

	@return { Buses: { [string]: { Muted: boolean, Soloed: boolean, Silent: boolean } }, Channels: { { Root: Instance, Name: string, Bus: string, Channels: string, Fader: AudioFader, Out: AudioFader, Inserts: { { Id: string, Effect: string, Instance: Instance } }, Muted: boolean, Soloed: boolean, Silent: boolean } }, Sources: { [string]: { Muted: boolean, Soloed: boolean, Silent: boolean } } }
]=]
function Channels:GetState()
	local buses = {}
	for _, bus in self._engine:GetBusNames() do
		buses[bus] = { Muted = self:IsMuted(bus), Soloed = self:IsSoloed(bus), Silent = self:IsSilent(bus) }
	end
	buses[MAIN] = { Muted = self:IsMuted(MAIN), Soloed = false, Silent = self:IsSilent(MAIN) }

	local channels = {}
	for _, channel in self._order do
		local root = channel.Root
		local inserts = {}
		for _, insert in channel.Inserts:GetInserts() do
			local instance = insert.Instance
			table.insert(inserts, {
				Id = instance.Name,
				-- The effect or transform name, as in Enums: AudioEqualizer -> Equalizer
				Effect = string.gsub(instance.ClassName, "^Audio", ""),
				Instance = instance,
			})
		end
		table.insert(channels, {
			Root = root,
			Name = channel.Name,
			Bus = channel.Bus,
			Channels = channel.Channels,
			Fader = channel.Fader.Instance,
			Out = channel.Out,
			Inserts = inserts,
			-- A source channel's source ID and stream ID; nil for a channel the desk adopted by hand
			SourceId = channel.SourceId,
			StreamId = channel.StreamId,
			Muted = self:IsMuted(root),
			Soloed = self:IsSoloed(root),
			Silent = self:IsSilent(root),
		})
	end

	-- Per source ID with channels, or muted or soloed: its mute, solo and silence
	local sources = {}
	local function addSource(id: string)
		if not sources[id] then
			sources[id] = { Muted = self:IsMuted(id), Soloed = self:IsSoloed(id), Silent = self:IsSilent(id) }
		end
	end
	for _, channel in self._order do
		if channel.SourceId then
			addSource(channel.SourceId)
		end
	end
	for target in self._muted do
		if typeof(target) == "string" and ids.isValid(target) then
			addSource(target)
		end
	end
	for target in self._soloed do
		if typeof(target) == "string" and ids.isValid(target) then
			addSource(target)
		end
	end

	return { Buses = buses, Channels = channels, Sources = sources }
end

-- Removes the channel made from `root`: its splice comes out, and the desk and presets let go of it
function Channels:_remove(root: Instance)
	local channel = self._channels[root]
	if not channel or self._destroyed then
		return
	end

	self._channels[root] = nil
	local index = table.find(self._order, channel)
	if index then
		table.remove(self._order, index)
	end
	self._muted[root] = nil
	self._soloed[root] = nil

	local connection = self._rootConnections[root]
	if connection then
		connection:Disconnect()
		self._rootConnections[root] = nil
	end
	if channel.StreamInstance then
		local list = self._streamChannels[channel.StreamInstance]
		local at = list and table.find(list, channel)
		if at then
			table.remove(list :: { any }, at)
		end
	end

	self._engine.Presets:_forgetChannel(channel)
	self._trove:Remove(channel)

	self:_applyMutes()
	self._changedEvent:Fire()
end

---------------------------------------------------------------------
-- Source channels

-- The resolved mix of source `id`, or nil when the mix doesn't set it
function Channels:_sourceMix(id: string): any
	local resolved = self._engine.Presets._resolved
	return resolved and resolved.Sources[id]
end

-- Whether streams of `id` should be channels: the mix sets it, it's muted or soloed, or a solo is on (a stream that
-- appears may need to go quiet)
function Channels:_wantsSource(id: string): boolean
	return self:_sourceMix(id) ~= nil or self._muted[id] ~= nil or next(self._soloed) ~= nil
end

-- The players (AudioPlayer, mic, TTS) a tagged stream stands for, and the bus they play through; no bus when it can't be found (yet)
function Channels:_streamRoots(instance: Instance): ({ Instance }, string?)
	local engine = self._engine
	local inputs: { [string]: Instance } = {}
	for bus, chain in engine.Inserts do
		inputs[bus] = chain.In
	end

	if trace.STREAMS[instance.ClassName] then
		local bus = trace.busOf(instance, inputs)
		return { instance }, bus
	end

	-- An emitter: the streams feeding it, except those with a source ID of their own
	local group = (instance :: AudioEmitter).AudioInteractionGroup
	local roots = {}
	for _, root in trace.rootsOf(instance) do
		if not engine.Sources:GetId(root) then
			table.insert(roots, root)
		end
	end
	return roots, if engine.Inserts[group] then group else nil
end

-- Adopts the players of one stream of source `id`. Returns its channels; none yet when its bus can't be found, in
-- which case it's tried again shortly
function Channels:_adoptStream(id: string, instance: Instance, streamId: string?): { any }
	local existing = self._streamChannels[instance]
	if existing and #existing > 0 then
		return existing
	end

	local roots, bus = self:_streamRoots(instance)
	if not bus or #roots == 0 then
		self:_retryStream(id, instance)
		return {}
	end

	local mix = self:_sourceMix(id)
	local name = (mix and mix.Name) or string.match(id, "^(.-)%-") or id

	local list = {}
	for _, root in roots do
		local channel = self:Adopt(root, { Bus = bus, Name = name })
		channel.SourceId = id
		channel.StreamId = streamId
		channel.StreamInstance = instance
		if not channel.PresetKey then
			nextKey += 1
			channel.PresetKey = "Source:" .. nextKey
		end
		table.insert(list, channel)
	end
	self._streamChannels[instance] = list
	self._changedEvent:Fire()
	return list
end

-- Tries a stream again a few times, while it's still a live stream of `id` and the mix still sets `id`
function Channels:_retryStream(id: string, instance: Instance)
	if self._pending[instance] then
		return
	end
	self._pending[instance] = true

	task.spawn(function()
		for _ = 1, RETRIES do
			task.wait(RETRY_INTERVAL)
			if self._destroyed or not self:_wantsSource(id) or self._engine.Sources:GetId(instance) ~= id then
				break
			end
			local roots, bus = self:_streamRoots(instance)
			if bus and #roots > 0 then
				self._pending[instance] = nil
				for _, channel in self:_adoptStream(id, instance, self._engine.Sources:GetStreamId(instance)) do
					self._engine.Presets:_applySourceChannel(channel)
				end
				return
			end
		end
		self._pending[instance] = nil
		if not self._destroyed and self:_wantsSource(id) and self._engine.Sources:GetId(instance) == id then
			warn(
				string.format(
					"Orchestra - %s on %s doesn't reach a mix bus, so it isn't mixed; wire it to an emitter or a bus",
					id,
					instance:GetFullName()
				)
			)
		end
	end)
end

-- Adopts every live stream of source `id` that isn't a channel yet, and returns all its channels. Presets calls this
-- for each source the mix sets
function Channels:_adoptSource(id: string): { any }
	local sources = self._engine.Sources
	local list = {}
	for _, instance in sources:GetInstances(id) do
		for _, channel in self:_adoptStream(id, instance, sources:GetStreamId(instance)) do
			table.insert(list, channel)
		end
	end
	return list
end

-- Every channel that plays a source's mix
function Channels:_sourceChannels(): { any }
	local list = {}
	for _, channel in self._order do
		if channel.SourceId then
			table.insert(list, channel)
		end
	end
	return list
end

function Channels:_onStreamAdded(id: string, instance: Instance)
	if not self:_wantsSource(id) then
		return
	end
	for _, channel in self:_adoptStream(id, instance, self._engine.Sources:GetStreamId(instance)) do
		self._engine.Presets:_applySourceChannel(channel)
	end
end

function Channels:_onStreamRemoved(instance: Instance)
	local list = self._streamChannels[instance]
	self._streamChannels[instance] = nil
	if not list then
		return
	end
	for _, channel in list do
		if channel.Root:IsDescendantOf(game) then
			-- Still there, just no longer a stream of the source (untagged, or moved out of the world): back to how the game made it
			channel.SourceId = nil
			channel.StreamId = nil
			channel.StreamInstance = nil
			self._engine.Presets:_resetSourceChannel(channel)
		else
			self:_remove(channel.Root)
		end
	end
	self._changedEvent:Fire()
end

-- Starts adopting streams of the sources the mix sets as they appear. Orchestra:Start calls it
function Channels:_watchSources()
	local sources = self._engine.Sources
	self._trove:Connect(sources.StreamAdded, function(id: string, instance: Instance)
		self:_onStreamAdded(id, instance)
	end)
	self._trove:Connect(sources.StreamRemoved, function(_id: string, instance: Instance)
		self:_onStreamRemoved(instance)
	end)
end

function Channels:Destroy()
	self._destroyed = true
	for _, connection in self._rootConnections do
		connection:Disconnect()
	end
	table.clear(self._rootConnections)
	self._trove:Destroy()
	table.clear(self._channels)
	table.clear(self._order)
end

return Channels
