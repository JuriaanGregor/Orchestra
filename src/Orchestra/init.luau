--!strict
local SoundService = game:GetService("SoundService")
local Players = game:GetService("Players")
local RunService = game:GetService("RunService")

-- Import > Packages
local Dependencies = require("@self/Dependencies")
local t = Dependencies.t
local Trove = Dependencies.Trove

-- Import > Enums
local Enums = require("@self/Enums")

-- Import > Configs
local Config = require("@self/Config")

-- Import > Presets
local Presets = require("@self/Presets")

-- Import > Studio
local Bridge = require("@self/Studio/Bridge")

-- Import > Channels
local Channels = require("@self/Channels")
local discover = require("@self/Channels/discover")

-- Import > Sources
local Sources = require("@self/Sources")
local Playlists = require("@self/Playlists")

-- Reserved: the Main layer's InsertChain is named `Inserts:Main`
local MAIN_NAME = "Main"

type StartOptions = {
	Buses: { string }?,
	Platform: Presets.Platform?,
	Presets: { [string]: string }?,
	Transition: Presets.Transition?,
}

local tStartOptions = t.optional(t.strictInterface({
	Buses = t.optional(t.array(t.string)),
	Platform = t.optional(t.literal("Mobile", "Desktop", "Console")),
	Presets = t.optional(t.strictInterface({
		Mobile = t.optional(t.string),
		Desktop = t.optional(t.string),
		Console = t.optional(t.string),
	})),
	Transition = t.optional(t.strictInterface({
		Time = t.optional(t.numberMin(0)),
		EasingStyle = t.optional(t.enum(Enum.EasingStyle)),
		EasingDirection = t.optional(t.enum(Enum.EasingDirection)),
	})),
}))

---------------------------------------------------------------------

local function createMaster(trove: Dependencies.Trove, fader: any)
	if not SoundService:FindFirstChild("Mixes") then
		error("SoundService is missing Mixes folder")
	end

	if SoundService.Mixes:FindFirstChild("Master") then
		error("SoundService already has Master mix bus")
	end

	local Master = fader.new(SoundService.Mixes, {
		Name = "Master",
	})

	trove:Add(Master)

	-- Return our master fader
	return Master
end

--[=[
	@class Orchestra
	@tag Engine

	The Orchestra engine: the module returns this object. Requiring it has no side effects; call [Orchestra:Start] on
	the client to build the mixer:

	```
	Listener:<bus> -> Inserts:<bus> -> MixBus:<bus> -> Trim:<bus> -> Mute:<bus> -> Inserts:Main -> Master -> Mute:Main -> MainOut
	```

	The Mute stages belong to the desk's mute and solo, see [Channels]. Each bus in [Config.MIX_BUSES] gets an `AudioListener` on the camera, filtered by `AudioInteractionGroup`. Give an
	emitter a bus name as its `AudioInteractionGroup` to send it to that bus.

	Every bus has an [InsertChain] before its Fader ([Orchestra.Inserts]) and a trim Fader after it for the player's
	volume ([Orchestra.Trims]). The buses sum into the Main layer's [InsertChain] ([Orchestra.MainInserts]), which
	feeds Master. Empty chains pass audio through unchanged.

	:::caution
	Set `SoundService.DefaultListenerLocation` to `None` in your place. Otherwise Roblox's default listener wires itself
	into `MainOut`, and emitters without an `AudioInteractionGroup` skip the mix buses. Game scripts can't set it.
	:::
]=]

--[=[
	@prop VERSION string
	@within Orchestra
	@readonly

	The Orchestra version.
]=]

--[=[
	@prop Started boolean
	@within Orchestra
	@readonly

	Whether [Orchestra:Start] has run.
]=]

--[=[
	@prop Enums Enums
	@within Orchestra
	@readonly

	The [Enums] used to pick component types.
]=]

--[=[
	@prop MainOut AudioDeviceOutput
	@within Orchestra
	@readonly

	The device output everything plays through. Set by [Orchestra:Start].
]=]

--[=[
	@prop Master Fader
	@within Orchestra
	@readonly

	The Master [Fader], wired into `MainOut`. Set by [Orchestra:Start].
]=]

--[=[
	@prop MainInserts InsertChain
	@within Orchestra
	@readonly

	The Main layer's [InsertChain]: every bus sums into it, and it feeds Master. Set by [Orchestra:Start].
]=]

--[=[
	@prop Mixes { [string]: Fader }
	@within Orchestra
	@readonly

	The mix bus Faders by bus name, see [Orchestra:AddMix].
]=]

--[=[
	@prop Inserts { [string]: InsertChain }
	@within Orchestra
	@readonly

	The [InsertChain] before each mix bus Fader, by bus name. Its `In` is the bus's input: wire into
	`Orchestra.Inserts[busName].In` to send audio to a bus.
]=]

--[=[
	@prop Trims { [string]: Fader }
	@within Orchestra
	@readonly

	The player trim [Fader] after each mix bus Fader, by bus name. Meant for the player's volume settings, see
	[Orchestra:SetPlayerVolume].
]=]

--[=[
	@prop Presets Presets
	@within Orchestra
	@readonly

	The engine's [Presets]: register presets before [Orchestra:Start], and Start applies the platform's preset.
]=]

--[=[
	@prop Channels Channels
	@within Orchestra
	@readonly

	Sources made into channels, and the desk's mute and solo, see [Channels].
]=]

--[=[
	@prop Sources Sources
	@within Orchestra
	@readonly

	Source IDs on the game's sounds, so the mix finds them again after streaming, respawns and new sessions, and the
	live streams that carry them, see [Sources].
]=]

--[=[
	@prop Playlists Playlists
	@within Orchestra
	@readonly

	Playlists on AudioPlayers: several assets for one sound, for variance, see [Playlists].
]=]

--[=[
	@prop InsertChain InsertChain
	@within Orchestra
	@readonly

	The [InsertChain] class, for `Orchestra.InsertChain.new`.
]=]

--[=[
	@prop Stream Stream
	@within Orchestra
	@readonly

	The [Stream] factory.
]=]

--[=[
	@prop Output Output
	@within Orchestra
	@readonly

	The [Output] factory.
]=]

--[=[
	@prop Effects Effects
	@within Orchestra
	@readonly

	The [Effects] factory.
]=]

--[=[
	@prop Transforms Transforms
	@within Orchestra
	@readonly

	The [Transforms] factory.
]=]

--[=[
	@prop Analyzers Analyzers
	@within Orchestra
	@readonly

	The [Analyzers] factory.
]=]

--[=[
	@prop Fader Fader
	@within Orchestra
	@readonly

	The [Fader] class, for `Orchestra.Fader.new`.
]=]

--[=[
	@prop Layer Layer
	@within Orchestra
	@readonly

	The [Layer] class, for `Orchestra.Layer.new`.
]=]

--[=[
	@prop Routing Routing
	@within Orchestra
	@readonly

	The [Routing] class.
]=]

--[=[
	@prop Wire Wire
	@within Orchestra
	@readonly

	The [Wire] class.
]=]
local Orchestra = {}
Orchestra.__index = Orchestra
Orchestra.VERSION = "0.1.0"

function Orchestra.new()
	local self = {}
	self.ClassName = "Orchestra"
	self._trove = Trove.new()

	self.Started = false

	-- Mix buses by name, filled by :AddMix
	self.Mixes = {}
	self.Inserts = {}
	self.Trims = {}
	-- The desk's mute stage after each trim, by bus name, and after Master
	self.MuteFaders = {}
	self.MainMute = nil
	-- The listener on each bus, by bus name, see Orchestra:AddListener
	self._listeners = {}
	-- Bus names in the order they were added
	self._busNames = {} :: { string }

	-- Expose our Enums, these are needed to create components through the factories
	self.Enums = Enums

	local comps = require("@self/Components")
	for compIndex, compValue in comps do
		self[compIndex] = compValue
	end

	local engine = setmetatable(self :: any, Orchestra)

	-- Presets can be registered before Start; Start applies them
	engine.Presets = Presets.new(engine)
	engine.Channels = Channels.new(engine)
	-- Tagging and making IDs work anywhere, before Start; Start begins watching the streams
	engine.Sources = Sources.new()
	-- Shared with the AudioPlayer component's SetContent
	engine.Playlists = Playlists.shared

	return engine
end

function Orchestra:__tostring()
	return string.format("Orchestra Engine | Version: %s", self.VERSION)
end

--[=[
	@within Orchestra
	Builds the mixer: `MainOut`, the Master Fader, the Main layer's [InsertChain], and a mix bus + listener for every
	bus. Then picks the platform and applies its preset, see [Presets].
	Errors on the server or on invalid options; warns and does nothing if already started.

	```lua
	Orchestra:Start({
		Buses = { "SFX", "Music", "UI", "Footsteps" }, -- default: Config.MIX_BUSES
		Platform = nil, -- nil = detect; or "Mobile" | "Desktop" | "Console" to force one
		Presets = { Console = "Living room" }, -- platform -> preset name, for presets not named after the platform
		Transition = { Time = 0.5 }, -- the default transition, for buses and presets that don't set one
	})
	```

	@param options { Buses: { string }?, Platform: ("Mobile" | "Desktop" | "Console")?, Presets: { Mobile: string?, Desktop: string?, Console: string? }?, Transition: { Time: number?, EasingStyle: Enum.EasingStyle?, EasingDirection: Enum.EasingDirection? }? }?
	@client
]=]
function Orchestra:Start(options: StartOptions?)
	if self.Started then
		warn("Orchestra:Start - Audio Engine already started")
		return
	end

	if not RunService:IsClient() then
		error("Orchestra:Start - The audio engine can only be started on the client")
	end

	assert(tStartOptions(options))

	local busNames: { string } = {}
	if options and options.Buses then
		for _, bus in options.Buses do
			if bus == "" or bus == MAIN_NAME then
				error(string.format("Orchestra:Start - '%s' can't be used as a bus name", bus))
			end
			-- A preset edit names a chain by bus name or source ID, so they mustn't be mistaken for each other
			if Sources.Ids.isValid(bus) then
				error(string.format("Orchestra:Start - '%s' looks like a source ID and can't be a bus name", bus))
			end

			if table.find(busNames, bus) then
				error(string.format("Orchestra:Start - Bus '%s' is listed twice", bus))
			end

			table.insert(busNames, bus)
		end
	else
		for _, bus in Config.MIX_BUSES:GetEnumItems() do
			table.insert(busNames, bus.Name)
		end
	end

	if SoundService:FindFirstChild("Mixes") then
		warn("Orchestra:Start - SoundService already has Mixes folder")
		return
	end

	self.Started = true

	-- Typed local: `self` is untyped here, so Luau would otherwise infer Trove's methods from their first use
	local trove: Dependencies.Trove = self._trove

	-- Note: SoundService.DefaultListenerLocation should be set to None in the place (game scripts can't set it).
	-- Otherwise Roblox's default listener wires itself into MainOut, letting ungrouped emitters bypass the mix buses.

	self.MainOut = trove:Construct(self.Output, Enums.Output.Device, SoundService, {
		Name = "MainOut",
		Player = Players.LocalPlayer,
	})

	-- Create Mixes folder
	local Mixes = Instance.new("Folder")
	Mixes.Name = "Mixes"
	Mixes.Parent = SoundService
	trove:Add(Mixes)

	-- Create our Master fader..
	self.Master = createMaster(trove, self.Fader)

	-- Master -> the desk's Main mute -> MainOut
	self.MainMute = trove:Construct(self.Fader, Mixes, { Name = "Mute:Main" })
	self.Master.Routing:WireTo(self.MainMute.In)
	self.MainMute.Routing:WireTo(self.MainOut.In)

	-- The Main layer's inserts: every bus sums into them, and they feed Master
	self.MainInserts = trove:Construct(self.InsertChain, Mixes, {
		Name = "Inserts:Main",
	})
	self.MainInserts.Routing:WireTo(self.Master.In)

	-- Add our mix buses
	for _, bus in busNames do
		self:AddMix(bus)
		self:AddListener(bus)
	end

	-- Streams of the sources the mix sets are adopted as they appear
	self.Channels:_watchSources()

	-- Pick the platform and apply its preset, without tweening
	self.Presets:_start(options and options.Platform, options and options.Presets, options and options.Transition)

	-- Follow the tagged sounds and their streams, and move playlists on as their players end
	self.Sources:Watch()
	self.Playlists:Watch()

	-- In Studio, the Orchestra plugin reaches the live mix through the bridge
	if RunService:IsStudio() then
		trove:Construct(Bridge, self)
	end
end

--[=[
	@within Orchestra
	Returns the mix bus names, in the order they were added.

	@return { string }
]=]
function Orchestra:GetBusNames(): { string }
	return table.clone(self._busNames)
end

local tAddMix = t.string

--[=[
	@within Orchestra
	Adds a mix bus in `SoundService.Mixes`: an [InsertChain] `Inserts:<busName>`, wired into the bus [Fader]
	`MixBus:<busName>`, wired into the player trim Fader `Trim:<busName>`, wired into the Main layer's inserts.
	Errors before [Orchestra:Start]; warns and returns nothing if the bus already exists. Call [Orchestra:AddListener]
	to give it a listener.

	@param busName string
	@return Fader? -- The bus Fader
]=]
function Orchestra:AddMix(busName: string)
	assert(tAddMix(busName))

	if not self.Started then
		error("Orchestra:AddMix - Call Orchestra:Start first")
	end

	if busName == "" or busName == MAIN_NAME then
		error(string.format("Orchestra:AddMix - '%s' can't be used as a bus name", busName))
	end

	-- Check if mix bus already exists
	if self.Mixes[busName] then
		warn("Orchestra:AddMix - Mix bus already exists: " .. busName)
		return
	end

	local trove: Dependencies.Trove = self._trove

	-- Inserts -> bus Fader -> player trim -> Main inserts
	local inserts = trove:Construct(self.InsertChain, SoundService.Mixes, {
		Name = string.format("Inserts:%s", busName),
	})

	local mixBus = trove:Construct(self.Fader, SoundService.Mixes, {
		Name = string.format("MixBus:%s", busName),
	})

	local trim = trove:Construct(self.Fader, SoundService.Mixes, {
		Name = string.format("Trim:%s", busName),
	})

	-- The desk's mute stage, see Channels
	local mute = trove:Construct(self.Fader, SoundService.Mixes, {
		Name = string.format("Mute:%s", busName),
	})

	inserts.Routing:WireTo(mixBus.In)
	mixBus.Routing:WireTo(trim.In)
	trim.Routing:WireTo(mute.In)
	mute.Routing:WireTo(self.MainInserts.In)

	self.Inserts[busName] = inserts
	self.Mixes[busName] = mixBus
	self.Trims[busName] = trim
	self.MuteFaders[busName] = mute
	table.insert(self._busNames, busName)

	-- A bus added after Start gets its volume from the active presets
	if self.Presets._started then
		self.Presets:_apply(false)
	end

	-- Return our mix bus
	return mixBus
end

local tSetPlayerVolume = t.tuple(t.string, t.numberConstrained(0, 3))

--[=[
	@within Orchestra
	Sets a bus's player trim volume, for the player's volume settings. Presets never change it.
	Errors if the bus doesn't exist.

	@param busName string -- An existing bus, see [Orchestra:AddMix]
	@param volume number -- 0 (silent) to 3, where 1 is unchanged
]=]
function Orchestra:SetPlayerVolume(busName: string, volume: number)
	assert(tSetPlayerVolume(busName, volume))

	local trim = self.Trims[busName]
	if not trim then
		error("Orchestra:SetPlayerVolume - Mix bus does not exist: " .. busName)
	end

	trim:Set(volume)
end

local tAddListener = t.string
--[=[
	@within Orchestra
	Adds an `AudioListener` on the camera for an existing mix bus, hearing emitters whose `AudioInteractionGroup` is
	`busName`, and wires it into that bus's inserts.

	@param busName string -- An existing bus, see [Orchestra:AddMix]
	@return AudioListener
	@client
]=]
function Orchestra:AddListener(busName: string)
	assert(tAddListener(busName))

	if not RunService:IsClient() then
		error("Orchestra:AddListener - Listeners can only be added on the client")
	end

	if not self.Mixes[busName] then
		error("Orchestra:AddListener - Mix bus does not exist for listener: " .. busName)
	end

	-- Create a new Audio Listener
	local listener = self._trove:Construct(self.Stream, Enums.Stream.Listener, game.Workspace.CurrentCamera, {
		Name = string.format("Listener:%s", busName),
		AudioInteractionGroup = busName,
	})

	-- Wire it to the appropriate mix bus
	listener.Routing:WireTo(self.Inserts[busName].In)
	self._listeners[busName] = listener

	return listener
end

--[=[
	@within Orchestra
	Returns the sources that feed a bus, found in the audio graph the game built: streams (AudioPlayer,
	AudioDeviceInput, AudioTextToSpeech) that reach an AudioEmitter whose `AudioInteractionGroup` is the bus (3D), or
	are wired straight into the bus's inserts (2D). A stream that reaches several emitters is one source.

	Each source is `{ Root: Instance, Name: string, Kind: "Player" | "Mic input" | "TTS", Space: "2D" | "3D",
	Emitters: { AudioEmitter } }`. Reads the graph only. Errors if the bus doesn't exist.

	@param busName string
	@return { Source }
]=]
function Orchestra:GetSources(busName: string)
	assert(t.string(busName))

	local inserts = self.Inserts[busName]
	if not inserts then
		error("Orchestra:GetSources - Mix bus does not exist: " .. busName, 2)
	end

	local listener = self._listeners[busName]
	return discover(busName, workspace, inserts.In, listener and listener.Instance)
end

--[=[
	@within Orchestra
	Makes a source found on a bus into a channel, with its own inserts, fader and mute. See [Channels:Adopt].

	@param root Instance -- The source's stream, from [Orchestra:GetSources]
	@param props { Bus: string, Name: string?, Channels: ("Mono" | "Stereo")? }
	@return Channel
]=]
function Orchestra:AdoptSource(root: Instance, props: { Bus: string, Name: string?, Channels: ("Mono" | "Stereo")? })
	return self.Channels:Adopt(root, props)
end

--[=[
	@within Orchestra
	Mutes or unmutes a bus, `"Main"`, or a channel (by its stream). A live desk control: presets never set it. See
	[Channels:SetMuted].

	@param target string | Instance
	@param muted boolean
]=]
function Orchestra:SetMuted(target: string | Instance, muted: boolean)
	self.Channels:SetMuted(target, muted)
end

--[=[
	@within Orchestra
	Solos or unsolos a bus or a channel (by its stream). A live desk control: presets never set it. See
	[Channels:SetSoloed].

	@param target string | Instance
	@param soloed boolean
]=]
function Orchestra:SetSoloed(target: string | Instance, soloed: boolean)
	self.Channels:SetSoloed(target, soloed)
end

-- Requiring Orchestra has no side effects: call `:Start()` on the client to set up the engine
return Orchestra.new()
