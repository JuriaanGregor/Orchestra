--!strict

-- Roblox Services
local SoundService = game:GetService("SoundService")

-- Import > Packages
local Dependencies = require("./Dependencies")
local t = Dependencies.t
local Trove = Dependencies.Trove

-- Import > Package
local Channel = require("./Components/Channel")

-- How long a mute or unmute takes, so it doesn't click
local MUTE_TIME = 0.03

local MAIN = "Main"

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

	A target is a bus name, `"Main"`, or a channel's stream (its `Root`).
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
	elseif target ~= MAIN and not self._engine.Mixes[target] then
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

	if soloed and typeof(target) == "Instance" then
		local bus = self._channels[target].Bus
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

-- Whether any channel on `bus` is soloed
function Channels:_busHasSoloedChannel(bus: string): boolean
	for root in self._soloed do
		if typeof(root) == "Instance" then
			local channel = self._channels[root]
			if channel and channel.Bus == bus then
				return true
			end
		end
	end
	return false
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
	local soloed: { [any]: boolean } = self._soloed
	return self:_busHasSoloedChannel(channel.Bus) == true and soloed[target] ~= true
end

--[=[
	@within Channels
	Whether a target is quiet now: muted, or solo-muted.

	@param target string | Instance
	@return boolean
]=]
function Channels:IsSilent(target: Target): boolean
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

	@return { Buses: { [string]: { Muted: boolean, Soloed: boolean, Silent: boolean } }, Channels: { { Root: Instance, Name: string, Bus: string, Channels: string, Fader: AudioFader, Out: AudioFader, Inserts: { { Id: string, Effect: string, Instance: Instance } }, Muted: boolean, Soloed: boolean, Silent: boolean } } }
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
			Muted = self:IsMuted(root),
			Soloed = self:IsSoloed(root),
			Silent = self:IsSilent(root),
		})
	end

	return { Buses = buses, Channels = channels }
end

function Channels:Destroy()
	self._trove:Destroy()
	table.clear(self._channels)
	table.clear(self._order)
end

return Channels
