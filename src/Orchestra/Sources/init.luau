--!strict
--[[
	Source IDs on the game's own sounds, and the live streams that carry them. See docs/design/source-ids.md.

	Instance requires only, and BindableEvents for signals: Jest 3.10 doesn't support require-by-string, and
	Sources.spec loads this module.
]]

-- Roblox Services
local CollectionService = game:GetService("CollectionService")
local Players = game:GetService("Players")
local SoundService = game:GetService("SoundService")

-- Import > Package
local ids = require(script.ids)

local ATTRIBUTE = "OrchestraId"
local STREAM_ATTRIBUTE = "OrchestraStreamId"
local TAG = "OrchestraSource"

-- What can carry an ID: the streams that start a sound, and emitters (whose ID applies to the streams reaching them)
local TAGGABLE = {
	AudioPlayer = true,
	AudioTextToSpeech = true,
	AudioDeviceInput = true,
	AudioEmitter = true,
}

-- Where a tagged instance counts as a live stream. Templates kept elsewhere (ReplicatedStorage, ServerStorage) don't
local LIVE_ROOTS: { Instance } = { workspace, SoundService, Players }

--[=[
	@class Sources
	@tag Engine

	Source IDs: a short, readable code stored on a sound, so the mix can find it again when the sound comes back.
	Streaming, respawns and new sessions all make new instances, but an instance's attributes and tags go with it.
	Reached through `Orchestra.Sources`.

	An ID is a name and a 5-letter code, like `Footsteps-KAFMR`. It goes on the stream (`AudioPlayer`,
	`AudioTextToSpeech`, `AudioDeviceInput`) or on an `AudioEmitter`, as the attribute `OrchestraId` and the tag
	`OrchestraSource`. Make IDs once while building the game, with [Sources:NewId], and keep them in the place or in your
	code: an ID made fresh each time the game runs can't be found again.

	Every instance with the same ID is a **stream** of that source, and all streams share one mix. Each stream also has a
	3-letter stream ID (attribute `OrchestraStreamId`) to tell it apart, shown as `Footsteps-KAFMR · TKM`. A stream counts
	while it's under Workspace, SoundService or Players.

	```lua
	-- Once, while building the game: prints something like Footsteps-KAFMR
	print(Orchestra.Sources:NewId("Footsteps"))

	-- In the game's code
	Orchestra.Sources:Tag(footstepsPlayer, "Footsteps-KAFMR")
	```
]=]

--[=[
	@prop StreamAdded RBXScriptSignal
	@within Sources
	@readonly

	Fires with `(id, instance, streamId)` when a stream of a source appears: placed in the world, streamed in, cloned, or
	tagged. Needs [Sources:Watch].
]=]

--[=[
	@prop StreamRemoved RBXScriptSignal
	@within Sources
	@readonly

	Fires with `(id, instance, streamId)` when a stream goes: streamed out, destroyed, moved out of the world, or untagged.
	Needs [Sources:Watch].
]=]

local Sources = {}
Sources.__index = Sources

-- The attribute, stream attribute and tag a source carries, and the ID helpers, for the plugin
Sources.ATTRIBUTE = ATTRIBUTE
Sources.STREAM_ATTRIBUTE = STREAM_ATTRIBUTE
Sources.TAG = TAG
Sources.Ids = ids

type Stream = { Id: string, StreamId: string }

function Sources.new(random: Random?)
	local self = setmetatable({}, Sources)
	self._random = random or Random.new()
	self._watching = false
	self._connections = {} :: { RBXScriptConnection }
	-- Per tracked instance: its connections, and the stream it is while live
	self._tracked = {} :: { [Instance]: { RBXScriptConnection } }
	self._live = {} :: { [Instance]: Stream }
	-- Live streams per source ID, in the order they appeared
	self._streams = {} :: { [string]: { Instance } }
	-- Stream IDs seen this session per source ID, so a stream that's streamed out keeps its stream ID for when it comes back
	self._seenStreams = {} :: { [string]: { [string]: boolean } }

	local added = Instance.new("BindableEvent")
	local removed = Instance.new("BindableEvent")
	self._addedEvent = added
	self._removedEvent = removed
	self.StreamAdded = added.Event
	self.StreamRemoved = removed.Event

	return self
end

function Sources:__tostring()
	return "Sources"
end

local function assertTaggable(instance: any, context: string)
	if typeof(instance) ~= "Instance" or not TAGGABLE[instance.ClassName] then
		error(
			string.format(
				"Sources:%s - expected an AudioPlayer, AudioTextToSpeech, AudioDeviceInput or AudioEmitter, got %s",
				context,
				if typeof(instance) == "Instance" then instance.ClassName else typeof(instance)
			),
			3
		)
	end
end

--[=[
	Gives `instance` the source ID `id`: sets the attribute and the tag. Errors when `id` isn't a well-formed ID, or
	`instance` can't carry one.

	Tag on the server, or in the place, so every client sees it: a tag set on a client stays on that client.

	@param instance Instance -- An AudioPlayer, AudioTextToSpeech, AudioDeviceInput or AudioEmitter
	@param id string -- A source ID, like `Footsteps-KAFMR`
	@param streamId string? -- This stream's own stream ID, for a stream saved in the place; left out, one is given when it appears
]=]
function Sources:Tag(instance: Instance, id: string, streamId: string?)
	assertTaggable(instance, "Tag")
	if not ids.isValid(id) then
		error(
			string.format(
				"Sources:Tag - %q isn't a source ID (a name and a 5-letter code, like Footsteps-KAFMR)",
				tostring(id)
			),
			2
		)
	end
	if streamId ~= nil and not ids.isValidStream(streamId) then
		error(string.format("Sources:Tag - %q isn't a stream ID (3 code letters, like TKM)", tostring(streamId)), 2)
	end
	instance:SetAttribute(ATTRIBUTE, id)
	if streamId then
		instance:SetAttribute(STREAM_ATTRIBUTE, streamId)
	end
	CollectionService:AddTag(instance, TAG)
end

--[=[
	Takes the source ID off `instance`: the attribute, the stream ID and the tag.
]=]
function Sources:Untag(instance: Instance)
	CollectionService:RemoveTag(instance, TAG)
	instance:SetAttribute(ATTRIBUTE, nil)
	instance:SetAttribute(STREAM_ATTRIBUTE, nil)
end

--[=[
	The source ID on `instance`, or nil when it has none (or a malformed one).

	@return string?
]=]
function Sources:GetId(instance: Instance): string?
	local id = instance:GetAttribute(ATTRIBUTE)
	return if typeof(id) == "string" and ids.isValid(id) then id else nil
end

--[=[
	The stream ID of `instance`: while watching, the one it has as a live stream; otherwise its attribute. Nil when it has
	none.

	@return string?
]=]
function Sources:GetStreamId(instance: Instance): string?
	local stream = self._live[instance]
	if stream then
		return stream.StreamId
	end
	local streamId = instance:GetAttribute(STREAM_ATTRIBUTE)
	return if ids.isValidStream(streamId) then streamId :: string else nil
end

--[=[
	Makes a new source ID, named after `name` ("Sword swing" becomes `SwordSwing-…`). Never one already on a tagged
	instance in the game, and its code never spells anything offensive.

	Use it once while building the game and keep the result: in the place, or pasted into your code.

	@param name string -- What the sound is
	@return string
]=]
function Sources:NewId(name: string): string
	local taken = {}
	for _, instance in CollectionService:GetTagged(TAG) do
		local id = instance:GetAttribute(ATTRIBUTE)
		if typeof(id) == "string" then
			taken[id] = true
		end
	end
	return ids.newId(ids.nameFrom(name), self._random, taken)
end

--[=[
	The live streams of the source `id`, in the order they appeared. Starts watching if it hasn't yet.

	@return { Instance }
]=]
function Sources:GetInstances(id: string): { Instance }
	self:Watch()
	return table.clone(self._streams[id] or {})
end

--[=[
	The source IDs that have live streams. Starts watching if it hasn't yet.

	@return { string }
]=]
function Sources:GetIds(): { string }
	self:Watch()
	local list = {}
	for id in self._streams do
		table.insert(list, id)
	end
	table.sort(list)
	return list
end

local function isLive(instance: Instance): boolean
	for _, root in LIVE_ROOTS do
		if instance:IsDescendantOf(root) then
			return true
		end
	end
	return false
end

-- The stream `instance` should be right now, or nil when it isn't one
function Sources:_wanted(instance: Instance): string?
	if not TAGGABLE[instance.ClassName] or not CollectionService:HasTag(instance, TAG) or not isLive(instance) then
		return nil
	end
	return self:GetId(instance)
end

function Sources:_remove(instance: Instance)
	local stream = self._live[instance]
	if not stream then
		return
	end
	self._live[instance] = nil
	local list = self._streams[stream.Id]
	if list then
		local index = table.find(list, instance)
		if index then
			table.remove(list, index)
		end
		if #list == 0 then
			self._streams[stream.Id] = nil
		end
	end
	self._removedEvent:Fire(stream.Id, instance, stream.StreamId)
end

function Sources:_add(instance: Instance, id: string)
	local list = self._streams[id] or {}
	self._streams[id] = list
	local seen = self._seenStreams[id] or {}
	self._seenStreams[id] = seen

	-- Keep the stream's own stream ID unless another live stream has it (a clone carries its template's)
	local inUse: { [string]: boolean } = {}
	for _, other in list do
		inUse[self._live[other].StreamId] = true
	end
	local attribute = instance:GetAttribute(STREAM_ATTRIBUTE)
	local streamId: string = if ids.isValidStream(attribute) then attribute :: string else ""
	if streamId == "" or inUse[streamId] then
		local _, code = ids.parse(id)
		-- Fresh ones also avoid stream IDs seen this session: their streams may stream back in
		local taken: { [string]: boolean } = table.clone(seen)
		for used in inUse do
			taken[used] = true
		end
		streamId = ids.newStreamId(code :: string, self._random, taken)
		instance:SetAttribute(STREAM_ATTRIBUTE, streamId)
	end

	seen[streamId] = true
	table.insert(list, instance)
	self._live[instance] = { Id = id, StreamId = streamId }
	self._addedEvent:Fire(id, instance, streamId)
end

-- Brings `instance` in line with what it should be: a stream of its source, of another one, or none
function Sources:_refresh(instance: Instance)
	local wanted = self:_wanted(instance)
	local current = self._live[instance]
	if current and current.Id == wanted then
		return
	end
	if current then
		self:_remove(instance)
	end
	if wanted then
		self:_add(instance, wanted)
	end
end

function Sources:_track(instance: Instance)
	if self._tracked[instance] then
		self:_refresh(instance)
		return
	end
	local function refresh()
		self:_refresh(instance)
	end
	self._tracked[instance] = {
		instance:GetAttributeChangedSignal(ATTRIBUTE):Connect(refresh),
		instance.AncestryChanged:Connect(refresh),
	}
	refresh()
end

function Sources:_untrack(instance: Instance)
	local connections = self._tracked[instance]
	if connections then
		for _, connection in connections do
			connection:Disconnect()
		end
		self._tracked[instance] = nil
	end
	self:_remove(instance)
end

--[=[
	Starts following the tagged instances in the game: [Sources:GetInstances], [Sources:GetIds] and the
	`StreamAdded` / `StreamRemoved` signals work from here on. [Orchestra:Start] calls it; calling it again does nothing.
]=]
function Sources:Watch()
	if self._watching then
		return
	end
	self._watching = true
	table.insert(
		self._connections,
		CollectionService:GetInstanceAddedSignal(TAG):Connect(function(instance)
			self:_track(instance)
		end)
	)
	table.insert(
		self._connections,
		CollectionService:GetInstanceRemovedSignal(TAG):Connect(function(instance)
			-- Untagged, or left the game; a tagged instance moved out of the world stays tracked
			if CollectionService:HasTag(instance, TAG) and instance:IsDescendantOf(game) then
				self:_refresh(instance)
			else
				self:_untrack(instance)
			end
		end)
	)
	for _, instance in CollectionService:GetTagged(TAG) do
		self:_track(instance)
	end
end

--[=[
	Stops watching and lets go of every stream, without firing `StreamRemoved`.
]=]
function Sources:Destroy()
	for _, connection in self._connections do
		connection:Disconnect()
	end
	for _, connections in self._tracked do
		for _, connection in connections do
			connection:Disconnect()
		end
	end
	table.clear(self._connections)
	table.clear(self._tracked)
	table.clear(self._live)
	table.clear(self._streams)
	self._watching = false
	self._addedEvent:Destroy()
	self._removedEvent:Destroy()
end

return Sources
