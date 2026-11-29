--!strict
--[[
	Source IDs on the game's own sounds, and the live copies that carry them. See docs/design/source-ids.md.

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
local COPY_ATTRIBUTE = "OrchestraCopyId"
local TAG = "OrchestraSource"

-- What can carry an ID: the streams that start a sound, and emitters (whose ID applies to the streams reaching them)
local TAGGABLE = {
	AudioPlayer = true,
	AudioTextToSpeech = true,
	AudioDeviceInput = true,
	AudioEmitter = true,
}

-- Where a tagged instance counts as a live copy. Templates kept elsewhere (ReplicatedStorage, ServerStorage) don't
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

	Every instance with the same ID is a **copy** of that source, and all copies share one mix. Each copy also has a
	3-letter copy ID (attribute `OrchestraCopyId`) to tell it apart, shown as `Footsteps-KAFMR · TKM`. A copy counts
	while it's under Workspace, SoundService or Players.

	```lua
	-- Once, while building the game: prints something like Footsteps-KAFMR
	print(Orchestra.Sources:NewId("Footsteps"))

	-- In the game's code
	Orchestra.Sources:Tag(footstepsPlayer, "Footsteps-KAFMR")
	```
]=]

--[=[
	@prop CopyAdded RBXScriptSignal
	@within Sources
	@readonly

	Fires with `(id, instance, copyId)` when a copy of a source appears: placed in the world, streamed in, cloned, or
	tagged. Needs [Sources:Watch].
]=]

--[=[
	@prop CopyRemoved RBXScriptSignal
	@within Sources
	@readonly

	Fires with `(id, instance, copyId)` when a copy goes: streamed out, destroyed, moved out of the world, or untagged.
	Needs [Sources:Watch].
]=]

local Sources = {}
Sources.__index = Sources

-- The attribute, copy attribute and tag a source carries, and the ID helpers, for the plugin
Sources.ATTRIBUTE = ATTRIBUTE
Sources.COPY_ATTRIBUTE = COPY_ATTRIBUTE
Sources.TAG = TAG
Sources.Ids = ids

type Copy = { Id: string, CopyId: string }

function Sources.new(random: Random?)
	local self = setmetatable({}, Sources)
	self._random = random or Random.new()
	self._watching = false
	self._connections = {} :: { RBXScriptConnection }
	-- Per tracked instance: its connections, and the copy it is while live
	self._tracked = {} :: { [Instance]: { RBXScriptConnection } }
	self._live = {} :: { [Instance]: Copy }
	-- Live copies per source ID, in the order they appeared
	self._copies = {} :: { [string]: { Instance } }
	-- Copy IDs seen this session per source ID, so a copy that's streamed out keeps its copy ID for when it comes back
	self._seenCopies = {} :: { [string]: { [string]: boolean } }

	local added = Instance.new("BindableEvent")
	local removed = Instance.new("BindableEvent")
	self._addedEvent = added
	self._removedEvent = removed
	self.CopyAdded = added.Event
	self.CopyRemoved = removed.Event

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
	@param copyId string? -- This copy's own copy ID, for a copy saved in the place; left out, one is given when it appears
]=]
function Sources:Tag(instance: Instance, id: string, copyId: string?)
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
	if copyId ~= nil and not ids.isValidCopy(copyId) then
		error(string.format("Sources:Tag - %q isn't a copy ID (3 code letters, like TKM)", tostring(copyId)), 2)
	end
	instance:SetAttribute(ATTRIBUTE, id)
	if copyId then
		instance:SetAttribute(COPY_ATTRIBUTE, copyId)
	end
	CollectionService:AddTag(instance, TAG)
end

--[=[
	Takes the source ID off `instance`: the attribute, the copy ID and the tag.
]=]
function Sources:Untag(instance: Instance)
	CollectionService:RemoveTag(instance, TAG)
	instance:SetAttribute(ATTRIBUTE, nil)
	instance:SetAttribute(COPY_ATTRIBUTE, nil)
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
	The copy ID of `instance`: while watching, the one it has as a live copy; otherwise its attribute. Nil when it has
	none.

	@return string?
]=]
function Sources:GetCopyId(instance: Instance): string?
	local copy = self._live[instance]
	if copy then
		return copy.CopyId
	end
	local copyId = instance:GetAttribute(COPY_ATTRIBUTE)
	return if ids.isValidCopy(copyId) then copyId :: string else nil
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
	The live copies of the source `id`, in the order they appeared. Starts watching if it hasn't yet.

	@return { Instance }
]=]
function Sources:GetInstances(id: string): { Instance }
	self:Watch()
	return table.clone(self._copies[id] or {})
end

--[=[
	The source IDs that have live copies. Starts watching if it hasn't yet.

	@return { string }
]=]
function Sources:GetIds(): { string }
	self:Watch()
	local list = {}
	for id in self._copies do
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

-- The copy `instance` should be right now, or nil when it isn't one
function Sources:_wanted(instance: Instance): string?
	if not TAGGABLE[instance.ClassName] or not CollectionService:HasTag(instance, TAG) or not isLive(instance) then
		return nil
	end
	return self:GetId(instance)
end

function Sources:_remove(instance: Instance)
	local copy = self._live[instance]
	if not copy then
		return
	end
	self._live[instance] = nil
	local list = self._copies[copy.Id]
	if list then
		local index = table.find(list, instance)
		if index then
			table.remove(list, index)
		end
		if #list == 0 then
			self._copies[copy.Id] = nil
		end
	end
	self._removedEvent:Fire(copy.Id, instance, copy.CopyId)
end

function Sources:_add(instance: Instance, id: string)
	local list = self._copies[id] or {}
	self._copies[id] = list
	local seen = self._seenCopies[id] or {}
	self._seenCopies[id] = seen

	-- Keep the copy's own copy ID unless another live copy has it (a clone carries its template's)
	local inUse: { [string]: boolean } = {}
	for _, other in list do
		inUse[self._live[other].CopyId] = true
	end
	local attribute = instance:GetAttribute(COPY_ATTRIBUTE)
	local copyId: string = if ids.isValidCopy(attribute) then attribute :: string else ""
	if copyId == "" or inUse[copyId] then
		local _, code = ids.parse(id)
		-- Fresh ones also avoid copy IDs seen this session: their copies may stream back in
		local taken: { [string]: boolean } = table.clone(seen)
		for used in inUse do
			taken[used] = true
		end
		copyId = ids.newCopyId(code :: string, self._random, taken)
		instance:SetAttribute(COPY_ATTRIBUTE, copyId)
	end

	seen[copyId] = true
	table.insert(list, instance)
	self._live[instance] = { Id = id, CopyId = copyId }
	self._addedEvent:Fire(id, instance, copyId)
end

-- Brings `instance` in line with what it should be: a copy of its source, of another one, or none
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
	`CopyAdded` / `CopyRemoved` signals work from here on. [Orchestra:Start] calls it; calling it again does nothing.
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
	Stops watching and lets go of every copy, without firing `CopyRemoved`.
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
	table.clear(self._copies)
	self._watching = false
	self._addedEvent:Destroy()
	self._removedEvent:Destroy()
end

return Sources
