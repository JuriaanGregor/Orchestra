--!strict
--[[
	Playlists on AudioPlayers: several assets for one sound, each play picking the next one its own way (see
	Utility/playlist). For variance: footsteps, impacts, barks.

	A playlist is kept on the AudioPlayer as attributes, so it goes wherever the instance goes and the desk can read and
	change it: `OrchestraPlaylist` (the assets, as JSON) and `OrchestraPlaylistMode`, with the tag `OrchestraPlaylist`.
	While watching (Orchestra:Start), a player moves on to its next asset when it ends; a looping player loops the asset
	it has. Stopping through Orchestra (AudioPlayer:Stop, or the desk) moves it on too.

	Instance requires only: Jest 3.10 doesn't support require-by-string, and Playlists.spec loads this module.
]]

local CollectionService = game:GetService("CollectionService")

local playlist = require(script.Parent.Utility.playlist)

local ASSETS_ATTRIBUTE = "OrchestraPlaylist"
local MODE_ATTRIBUTE = "OrchestraPlaylistMode"
local TAG = "OrchestraPlaylist"

export type Mode = playlist.Mode

--[=[
	@class Playlists
	@tag Engine

	Several assets for one AudioPlayer, for variance in audio design. Reached through `Orchestra.Playlists`, or the
	[AudioPlayer] component's `SetContent`.

	```lua
	Orchestra.Playlists:Set(footstepsPlayer, { 1234, 5678, 9012 }, "Random")
	```

	Modes: `Random` (never the same asset twice in a row), `Shuffle` (every asset once, then a new order) and
	`Sequential` (in order, wrapping around). The player moves on to its next asset when it ends (a looping player
	loops the one it has), and when it's stopped through Orchestra.
]=]

local Playlists = {}
Playlists.__index = Playlists

Playlists.ASSETS_ATTRIBUTE = ASSETS_ATTRIBUTE
Playlists.MODE_ATTRIBUTE = MODE_ATTRIBUTE
Playlists.TAG = TAG
Playlists.Modes = playlist.MODES

function Playlists.new(random: Random?)
	local self = setmetatable({}, Playlists) :: any
	self._random = random or Random.new()
	-- Weak keys: a player that's gone takes its state with it
	self._states = setmetatable({}, { __mode = "k" }) :: any
	self._watching = false
	self._connections = {} :: { RBXScriptConnection }
	self._tracked = {} :: { [AudioPlayer]: { RBXScriptConnection } }
	return self
end

function Playlists:__tostring()
	return "Playlists"
end

local function assertPlayer(player: any, context: string)
	if typeof(player) ~= "Instance" or not player:IsA("AudioPlayer") then
		error(string.format("Playlists:%s - expected an AudioPlayer", context), 3)
	end
end

-- The playlist state for `player`, read from its attributes when it changed or is new
function Playlists:_state(player: AudioPlayer): playlist.State?
	local assets = playlist.decode(player:GetAttribute(ASSETS_ATTRIBUTE))
	if #assets == 0 then
		self._states[player] = nil
		return nil
	end
	local mode = player:GetAttribute(MODE_ATTRIBUTE)
	local modeName: Mode = if playlist.isMode(mode) then mode :: Mode else "Random"

	local state = self._states[player]
	local same = state ~= nil and state.Mode == modeName and #state.Assets == #assets
	if same and state then
		for index, asset in assets do
			if state.Assets[index] ~= asset then
				same = false
				break
			end
		end
	end
	if not same then
		state = playlist.new(assets, modeName)
		-- Start from what it has, when that's one of them
		local current = table.find(assets, player.Asset)
		if current and state then
			state.Current = current
		end
		self._states[player] = state
	end
	return state
end

-- Puts the next asset on `player`. Nothing while it plays (it moves on when it ends) unless `force`
function Playlists:_advance(player: AudioPlayer, force: boolean?)
	if player.IsPlaying and not force then
		return
	end
	local state = self:_state(player)
	if not state then
		return
	end
	local asset = playlist.next(state, self._random)
	if asset and asset ~= player.Asset then
		player.Asset = asset
	end
end

--[=[
	Gives `player` a playlist. Assets are asset ids (`1234`, `"1234"` or `"rbxassetid://1234"`). Picks the first one
	now, unless the player is playing: then it moves on when it ends. Errors on an asset that isn't an asset id.

	@param player AudioPlayer
	@param assets { string | number }
	@param mode ("Random" | "Shuffle" | "Sequential")? -- Default Random
]=]
function Playlists:Set(player: AudioPlayer, assets: { string | number }, mode: Mode?)
	assertPlayer(player, "Set")
	if mode ~= nil and not playlist.isMode(mode) then
		error("Playlists:Set - mode is Random, Shuffle or Sequential", 2)
	end
	local list = {}
	for _, asset in assets do
		local normalized = playlist.normalize(asset)
		if not normalized then
			error(string.format("Playlists:Set - %s isn't an asset id", tostring(asset)), 2)
		end
		table.insert(list, normalized)
	end

	player:SetAttribute(ASSETS_ATTRIBUTE, playlist.encode(list))
	player:SetAttribute(MODE_ATTRIBUTE, mode or "Random")
	if #list > 0 then
		CollectionService:AddTag(player, TAG)
		-- Follow it now: the tag's added signal can come a moment later, after another change
		if self._watching then
			self:_track(player)
		end
	else
		CollectionService:RemoveTag(player, TAG)
	end
	self._states[player] = nil
	if #list > 0 and not player.IsPlaying then
		local state = self:_state(player) :: playlist.State
		-- A fresh pick, not the asset it happened to have
		state.Current = 0
		local first = playlist.next(state, self._random)
		if first then
			player.Asset = first
		end
	end
end

--[=[
	Takes the playlist off `player`; it keeps the asset it has.
]=]
function Playlists:Clear(player: AudioPlayer)
	assertPlayer(player, "Clear")
	player:SetAttribute(ASSETS_ATTRIBUTE, nil)
	player:SetAttribute(MODE_ATTRIBUTE, nil)
	CollectionService:RemoveTag(player, TAG)
	self._states[player] = nil
end

--[=[
	The playlist on `player`: its assets, mode, and the asset it has now. Nil when it has none.

	@return { Assets: { string }, Mode: "Random" | "Shuffle" | "Sequential", Current: string }?
]=]
function Playlists:Get(player: AudioPlayer): { Assets: { string }, Mode: Mode, Current: string }?
	assertPlayer(player, "Get")
	local state = self:_state(player)
	if not state then
		return nil
	end
	return { Assets = table.clone(state.Assets), Mode = state.Mode, Current = player.Asset }
end

--[=[
	Moves `player` on to its next asset now, even while it plays (it then plays the new one). Does nothing without a
	playlist.
]=]
function Playlists:Next(player: AudioPlayer)
	assertPlayer(player, "Next")
	self:_advance(player, true)
end

-- The playlist on `player` changed: it keeps its asset when that's still in the list, else picks one (unless playing)
function Playlists:_changed(player: AudioPlayer)
	local state = self:_state(player)
	if not state or player.IsPlaying or table.find(state.Assets, player.Asset) then
		return
	end
	state.Current = 0
	local first = playlist.next(state, self._random)
	if first then
		player.Asset = first
	end
end

function Playlists:_track(player: Instance)
	if not player:IsA("AudioPlayer") or self._tracked[player] then
		return
	end
	local audioPlayer = player :: AudioPlayer
	local tracked: any = self._tracked
	tracked[audioPlayer] = {
		audioPlayer.Ended:Connect(function()
			self:_advance(audioPlayer)
		end),
		audioPlayer:GetAttributeChangedSignal(ASSETS_ATTRIBUTE):Connect(function()
			self:_changed(audioPlayer)
		end),
		audioPlayer:GetAttributeChangedSignal(MODE_ATTRIBUTE):Connect(function()
			self:_state(audioPlayer)
		end),
	}
end

function Playlists:_untrack(player: Instance)
	local connections = self._tracked[player :: AudioPlayer]
	if connections then
		for _, connection in connections do
			connection:Disconnect()
		end
		self._tracked[player :: AudioPlayer] = nil
	end
end

--[=[
	Starts following the players with a playlist, so they move on when they end. [Orchestra:Start] calls it; calling it
	again does nothing.
]=]
function Playlists:Watch()
	if self._watching then
		return
	end
	self._watching = true
	table.insert(
		self._connections,
		CollectionService:GetInstanceAddedSignal(TAG):Connect(function(player)
			self:_track(player)
		end)
	)
	table.insert(
		self._connections,
		CollectionService:GetInstanceRemovedSignal(TAG):Connect(function(player)
			self:_untrack(player)
		end)
	)
	for _, player in CollectionService:GetTagged(TAG) do
		self:_track(player)
	end
end

function Playlists:Destroy()
	for _, connection in self._connections do
		connection:Disconnect()
	end
	for player in self._tracked do
		self:_untrack(player)
	end
	table.clear(self._connections)
	self._watching = false
end

-- The one the engine and the AudioPlayer component share
Playlists.shared = Playlists.new() :: any

return Playlists
