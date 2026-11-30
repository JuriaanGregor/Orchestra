--!strict

-- Roblox Services
local RunService = game:GetService("RunService")

-- Import > Packages
local Dependencies = require("../../Dependencies")
local t = Dependencies.t
local Trove = Dependencies.Trove

-- Types
local Types = require("../../Types")

-- Imports > Package
local applyInstanceProps = require("../../Instances/applyInstanceProps")
local bindLifetime = require("../../Instances/bindLifetime")
local Routing = require("../Routing")
local Playlists = require("../../Playlists")

-- Functions
local tResolveAssetId = t.union(t.string, t.number, t.instanceIsA("Sound"))
local function ResolveAssetId(asset: string | number | Sound): string?
	assert(tResolveAssetId(asset))
	if typeof(asset) == "string" then
		if string.match(asset, "rbxassetid://") then
			return asset
		elseif string.match(asset, "rbxasset://") then
			if not RunService:IsStudio() then
				error(
					string.format(
						"Asset paths starting with 'rbxasset://' are only supported in Studio, got %s.",
						tostring(asset)
					),
					2
				)
			end

			-- Check or the path ends with a file extension and check or that file extension is .wav, .mp3, .ogg
			local ALLOWED_EXTENSIONS = { ".wav", ".mp3", ".ogg" }
			local hasAllowedExtension = false
			for _, ext in ALLOWED_EXTENSIONS do
				if string.match(asset, ext .. "$") then
					hasAllowedExtension = true
					break
				end
			end

			if not hasAllowedExtension then
				error(
					string.format(
						"Invalid asset path format for %s. Expected a path starting with 'rbxasset://' and ending with .wav, .mp3, .ogg extension.",
						tostring(asset)
					),
					2
				)
			end

			return asset
		end
	elseif typeof(asset) == "number" then
		return "rbxassetid://" .. asset
	elseif typeof(asset) == "Instance" and asset:IsA("Sound") then
		return asset.SoundId
	end

	return nil
end

local tCreatePlayer = t.tuple(t.Instance, t.optional(t.map(t.string, t.any)))
local function CreatePlayer(parent: Instance, props: { [string]: any }?): AudioPlayer
	assert(tCreatePlayer(parent, props))

	local audioPlayer = Instance.new("AudioPlayer") :: AudioPlayer
	audioPlayer.Parent = parent

	-- Work on a copy, we strip and rewrite the asset fields below
	props = if props then table.clone(props) else nil

	-- Let's find our assetId if we have one
	local assetId: any? = nil

	if props then
		local ASSET_FIELDS = { "Asset", "AssetId", "Sound", "SoundId", "Content" }
		for _, field in ASSET_FIELDS do
			if props[field] then
				if assetId then
					warn(
						"Multiple asset fields found in props for AudioPlayer. This can lead to unexpected behavior. Found multiple of the following fields: "
							.. table.concat(ASSET_FIELDS, ", ")
					)
					break
				end

				-- Resolve the assetId from the field
				local id = ResolveAssetId(props[field])

				if id then
					assetId = id
				else
					warn("Failed to resolve asset id from field " .. field .. " with value: " .. tostring(props[field]))
				end

				props[field] = nil
			end
		end

		if assetId then
			props.Asset = assetId
		end
	end

	-- Apply properties
	applyInstanceProps(audioPlayer, props and props or {})

	-- Return our object
	return audioPlayer
end

---------------------------------------------------------------------
local AudioPlayer = {}
AudioPlayer.__index = AudioPlayer

--[=[
	@class AudioPlayer
	@tag Stream

	Wraps an `AudioPlayer`, which plays an audio asset.

	The asset can be passed in `props` as `Asset`, `AssetId`, `SoundId`, `Sound` or `Content`: an `rbxassetid://` string, an asset id number, or a `Sound` to copy the id from.

	For variance, give it a playlist instead with [AudioPlayer:SetContent]: several assets, each play picking the next
	one (see [Playlists]).

	Transport: [AudioPlayer:Start] plays from the start, [AudioPlayer:Play] carries on from where it is,
	[AudioPlayer:Pause] stops and keeps the position, [AudioPlayer:Stop] stops and rewinds (and moves a playlist on).

	Create one with `Orchestra.Stream.new(Enums.Stream.Player, parent, props)`.
]=]

--[=[
	@prop Instance AudioPlayer
	@within AudioPlayer
	@readonly

	The wrapped `AudioPlayer` instance.
]=]

--[=[
	@prop Routing Routing
	@within AudioPlayer
	@readonly

	Wires this component to others, see [Routing].
]=]

--[=[
	@prop Out AudioPlayer
	@within AudioPlayer
	@readonly

	The instance to wire from (same as `Instance`).
]=]

--[=[
	@prop Ended RBXScriptSignal
	@within AudioPlayer
	@readonly

	The instance's `Ended` event, fired when playback reaches the end.
]=]

--[=[
	@prop Looped RBXScriptSignal
	@within AudioPlayer
	@readonly

	The instance's `Looped` event, fired each time playback loops.
]=]

local tAudioPlayer = t.tuple(t.Instance, t.optional(t.map(t.string, t.any)))

-- The loop region a new AudioPlayer has: the whole asset
local DEFAULT_LOOP_REGION = Instance.new("AudioPlayer").LoopRegion

--[=[
	Creates a new AudioPlayer under `parent`. Usually created through `Orchestra.Stream.new`.

	@param parent Instance -- Where the `AudioPlayer` instance is created
	@param props { [string]: any }? -- Properties to apply to the instance (any of its Roblox properties, plus `Name`, `Tags` and `Attributes`)
	@return AudioPlayer
]=]
function AudioPlayer.new(parent: Instance, props: { [string]: any }?): Types.AUPlayback
	assert(tAudioPlayer(parent, props))

	-- Create a new Audio Player
	local self = {}
	self.Type = "Stream"
	self.ClassName = "AudioPlayer"

	-- Create our Trove
	self._trove = Trove.new()

	-- Create our Audio Instance
	self.Instance = CreatePlayer(parent, props)

	-- Create our Routing
	self.Routing = Routing.new(self.Instance)

	-- Create our Signals
	self.Ended = self.Instance.Ended
	self.Looped = self.Instance.Looped

	self._trove:Connect(self.Instance:GetPropertyChangedSignal("TimeLength"), function()
		--self.Loaded:Fire(self.Instance.TimeLength)
	end)

	-- Expose our members
	self.Out = self.Instance

	-- Destroying the instance cleans us up, and Destroy() removes the instance and its wires
	bindLifetime(self._trove, self.Instance, self.Routing)

	return setmetatable(self :: any, AudioPlayer) :: Types.AUPlayback
end

-- Where playback starts: the loop region's start while looping, else the playback region's
local function startOf(player: AudioPlayer): number
	local region = if player.Looping then player.LoopRegion else player.PlaybackRegion
	return math.max(region.Min, 0)
end

--[=[
	Plays the audio from where it is: after [AudioPlayer:Pause], it carries on.

	@return number -- The length of the loaded asset in seconds (`TimeLength`)
]=]
function AudioPlayer:Play()
	self.Instance:Play()

	return self.Instance.TimeLength
end

--[=[
	Plays the audio from the start (the loop region's start while looping).

	@return number -- The length of the loaded asset in seconds (`TimeLength`)
]=]
function AudioPlayer:Start()
	self.Instance.TimePosition = startOf(self.Instance)
	self.Instance:Play()

	return self.Instance.TimeLength
end

--[=[
	Pauses the audio, keeping its position: [AudioPlayer:Play] carries on from there.
]=]
function AudioPlayer:Pause()
	-- An AudioPlayer's Stop keeps its position
	self.Instance:Stop()
end

--[=[
	Stops the audio and rewinds it to the start. With a playlist, the next play is the next asset.
]=]
function AudioPlayer:Stop()
	self.Instance:Stop()
	self.Instance.TimePosition = startOf(self.Instance)
	Playlists.shared:Next(self.Instance)
end

--[=[
	Sets what it plays: one asset, or a playlist of several for variance (see [Playlists]). Assets are asset ids
	(`1234`, `"1234"` or `"rbxassetid://1234"`).

	```lua
	player:SetContent(1234)
	player:SetContent({ 1234, 5678, 9012 }, "Shuffle")
	```

	@param content string | number | { string | number }
	@param mode ("Random" | "Shuffle" | "Sequential")? -- How a playlist picks its next asset. Default Random
]=]
function AudioPlayer:SetContent(content: string | number | { string | number }, mode: Playlists.Mode?)
	if typeof(content) == "table" then
		Playlists.shared:Set(self.Instance, content, mode)
		return
	end
	Playlists.shared:Clear(self.Instance)
	self.Instance.Asset = ResolveAssetId(content) :: string
end

--[=[
	What it plays: its assets (one, without a playlist), the playlist's mode, and the asset it has now.

	@return { Assets: { string }, Mode: ("Random" | "Shuffle" | "Sequential")?, Current: string }
]=]
function AudioPlayer:GetContent(): { Assets: { string }, Mode: Playlists.Mode?, Current: string }
	local current = Playlists.shared:Get(self.Instance)
	if current then
		return { Assets = current.Assets, Mode = current.Mode, Current = current.Current }
	end
	local asset = self.Instance.Asset
	return { Assets = if asset ~= "" then { asset } else {}, Mode = nil, Current = asset }
end

--[=[
	Loops the audio, or not. While looping, it plays the loop region over and over (see [AudioPlayer:SetLoopRegion]);
	a playlist stays on its asset until it stops.

	@param looping boolean
]=]
function AudioPlayer:SetLooping(looping: boolean)
	assert(t.boolean(looping))
	self.Instance.Looping = looping
end

--[=[
	Sets the part that loops, in seconds from the start of the asset.

	@param from number
	@param to number -- After `from`
]=]
function AudioPlayer:SetLoopRegion(from: number, to: number)
	assert(t.tuple(t.numberMin(0), t.number)(from, to))
	if to <= from then
		error("AudioPlayer:SetLoopRegion - the end must come after the start", 2)
	end
	self.Instance.LoopRegion = NumberRange.new(from, to)
end

--[=[
	Loops the whole asset again.
]=]
function AudioPlayer:ClearLoopRegion()
	self.Instance.LoopRegion = DEFAULT_LOOP_REGION
end

--[=[
	Destroys the AudioPlayer: its instance, and every wire into or out of it.
	Destroying the instance directly does the same.
]=]
function AudioPlayer:Destroy()
	self._trove:Destroy()
end

return AudioPlayer
