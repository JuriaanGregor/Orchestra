--!strict
--[[
	Source IDs on the place's sounds, in edit mode (see docs/design/source-ids.md):

	- list: every tagged sound in the place, grouped by source ID, with the streams that play a different sound from the
	  rest marked (most likely a Studio Duplicate that kept the ID)
	- tag: gives the selected sounds one source ID (a new one, or one already in the place): they become streams of one
	  source, each with its own stream ID, kept in the place so it lasts through streaming and new sessions
	- untag: takes the source ID off
	- inspect / apply: a source ID assigned on the desk in a playtest (a PendingTags entry), put on the same sound here

	Every change is one step in Studio's undo history.

	Statuses for a pending tag:
	- Ready: the sound is here, of the same class, without an ID
	- Done: it already has this ID
	- Retag: it has another ID; Apply anyway replaces it
	- Ambiguous: more than one instance has that path (siblings with the same name); tag it from the Sources panel
	- Missing: nothing at that path: the game creates the sound itself, so the ID goes in its code
	- WrongClass: something else is at that path now
	- OtherPlace: assigned in another place
]]

local ChangeHistoryService = game:GetService("ChangeHistoryService")
local CollectionService = game:GetService("CollectionService")

local Sources = require(script.Parent.Orchestra.Sources)
local trace = require(script.Parent.Orchestra.Channels.trace)
local PendingTags = require(script.Parent.PendingTags)
local paths = require(script.Parent.Util.paths)
local tagging = require(script.Parent.Util.tagging)

local ids = Sources.Ids

export type Status = "Ready" | "Done" | "Retag" | "Ambiguous" | "Missing" | "WrongClass" | "OtherPlace"

export type Inspection = {
	Status: Status,
	-- Why it isn't Ready, in a sentence
	Message: string?,
	-- Whether "Apply anyway" can override the status
	Forceable: boolean,
	Instance: Instance?,
	-- For a sound the game creates: the line to add where it's created
	CodeLine: string?,
}

export type Stream = {
	Instance: Instance,
	StreamId: string?,
	ClassName: string,
	-- What it plays: its asset (an emitter: the assets of the streams feeding it)
	Sound: string,
	-- It plays a different sound from most streams of its source
	Odd: boolean,
}

export type Tagged = {
	Id: string,
	-- The ID's name part
	Name: string,
	Streams: { Stream },
	-- Its streams don't all play the same sound
	Mixed: boolean,
}

-- One registry for reading and writing tags; it never watches, so it costs nothing in edit mode
local sources = Sources.new() :: any

local Tagging = {}

-- What a sound is called on the panel: its own name, or its parent's while it has the default name
function Tagging.nameOf(instance: Instance): string
	local parent = instance.Parent
	return tagging.displayName(instance.Name, instance.ClassName, parent and parent.Name)
end

-- Runs `change` as one step in Studio's undo history
local function recorded(name: string, change: () -> ())
	local ok, recording = pcall(function()
		return ChangeHistoryService:TryBeginRecording(name)
	end)
	local done: boolean, problem: any = pcall(change :: any)
	if ok and recording then
		ChangeHistoryService:FinishRecording(
			recording,
			if done then Enum.FinishRecordingOperation.Commit else Enum.FinishRecordingOperation.Cancel
		)
	end
	if not done then
		error(problem, 0)
	end
end

-- What a tagged stream or emitter plays, to compare streams: an asset, a text to speech's text, or a mic
local function soundOf(instance: Instance): string
	local streams: { Instance } = if instance:IsA("AudioEmitter") then trace.rootsOf(instance) else { instance }
	local parts = {}
	for _, stream in streams do
		if stream:IsA("AudioPlayer") then
			table.insert(parts, stream.Asset)
		elseif stream:IsA("AudioTextToSpeech") then
			table.insert(parts, "tts:" .. stream.Text)
		elseif stream:IsA("AudioDeviceInput") then
			table.insert(parts, "mic")
		end
	end
	table.sort(parts)
	return table.concat(parts, "+")
end

-- Every tagged sound in the place, grouped by source ID, sorted by ID; streams in Explorer order
function Tagging.list(): { Tagged }
	local byId: { [string]: Tagged } = {}
	local list: { Tagged } = {}
	for _, instance in CollectionService:GetTagged(Sources.TAG) do
		local id = sources:GetId(instance)
		if not id then
			continue
		end
		-- Named like the ID: its streams may be called Lantern1, Lantern2, ...
		local group: Tagged = byId[id]
			or { Id = id, Name = string.match(id, "^(.-)%-") or id, Streams = {}, Mixed = false }
		if not byId[id] then
			byId[id] = group
			table.insert(list, group)
		end
		table.insert(group.Streams, {
			Instance = instance,
			StreamId = sources:GetStreamId(instance),
			ClassName = instance.ClassName,
			Sound = soundOf(instance),
			Odd = false,
		})
	end
	table.sort(list, function(a, b)
		return a.Id < b.Id
	end)
	for _, group in list do
		table.sort(group.Streams, function(a, b)
			return a.Instance:GetFullName() < b.Instance:GetFullName()
		end)
		local sounds = {}
		for _, stream in group.Streams do
			table.insert(sounds, stream.Sound)
		end
		local mixed, odd = tagging.oddOnes(sounds)
		group.Mixed = mixed
		for index, stream in group.Streams do
			stream.Odd = odd[index]
		end
	end
	return list
end

-- The stream IDs already used by streams of `id` in the place
local function streamIdsOf(id: string): { [string]: boolean }
	local taken = {}
	for _, instance in CollectionService:GetTagged(Sources.TAG) do
		if sources:GetId(instance) == id then
			local streamId = sources:GetStreamId(instance)
			if streamId then
				taken[streamId] = true
			end
		end
	end
	return taken
end

--[[
	Gives `instances` the source ID `id`, or a new one named after the first sound. They become streams of one source,
	each with a stream ID of its own. Ones that can't carry an ID are skipped. Returns the ID and how many were tagged.
]]
function Tagging.tag(instances: { Instance }, id: string?): (string, number)
	local list = {}
	for _, instance in instances do
		if tagging.isTaggable(instance.ClassName) then
			table.insert(list, instance)
		end
	end
	if #list == 0 then
		error("Select an AudioPlayer, AudioTextToSpeech, AudioDeviceInput or AudioEmitter to tag", 0)
	end
	if id ~= nil and not ids.isValid(id) then
		error(string.format("%q isn't a source ID", id), 0)
	end

	local sourceId = id or sources:NewId(tagging.groupName(Tagging.nameOf(list[1]), #list))
	local _, code = ids.parse(sourceId)
	local taken = streamIdsOf(sourceId)
	local count = 0

	recorded("Orchestra: tag " .. sourceId, function()
		for _, instance in list do
			if sources:GetId(instance) == sourceId and sources:GetStreamId(instance) then
				continue
			end
			local streamId = ids.newStreamId(code :: string, nil, taken)
			taken[streamId] = true
			sources:Tag(instance, sourceId, streamId)
			count += 1
		end
	end)

	return sourceId, count
end

-- Takes the source ID off `instances`. Returns how many had one
function Tagging.untag(instances: { Instance }): number
	local count = 0
	recorded("Orchestra: untag", function()
		for _, instance in instances do
			if sources:GetId(instance) or CollectionService:HasTag(instance, Sources.TAG) then
				sources:Untag(instance)
				count += 1
			end
		end
	end)
	return count
end

-- Whether a pending tag can be applied to the place, and to what
function Tagging.inspect(entry: PendingTags.Entry): Inspection
	if not PendingTags.isThisPlace(entry) then
		return { Status = "OtherPlace", Message = "Assigned in another place.", Forceable = false }
	end

	local found, count = paths.findAll(entry.Path)
	if not found then
		return {
			Status = "Missing",
			Message = "This sound isn't in the place: the game creates it. Tag it in the code that creates it:",
			Forceable = false,
			CodeLine = tagging.codeLine(entry.SourceId, entry.ClassName),
		}
	end
	if count > 1 then
		return {
			Status = "Ambiguous",
			Message = string.format(
				"%d instances have this path (siblings share a name). Tag the right one from the Sources panel.",
				count
			),
			Forceable = false,
		}
	end
	if found.ClassName ~= entry.ClassName then
		return {
			Status = "WrongClass",
			Message = string.format("A %s is at this path now, not a %s.", found.ClassName, entry.ClassName),
			Forceable = false,
		}
	end

	local current = sources:GetId(found)
	if current == entry.SourceId then
		return { Status = "Done", Message = "It already has this ID.", Forceable = false, Instance = found }
	elseif current then
		return {
			Status = "Retag",
			Message = string.format("It has %s. Applying replaces it.", current),
			Forceable = true,
			Instance = found,
		}
	end
	return { Status = "Ready", Forceable = false, Instance = found }
end

-- Puts a pending tag on its sound and removes it from the list. `force` replaces an ID it already has
function Tagging.apply(plugin: Plugin, entry: PendingTags.Entry, force: boolean?): Instance
	local inspection = Tagging.inspect(entry)
	if inspection.Status == "Done" then
		PendingTags.remove(plugin, entry.Id)
		return inspection.Instance :: Instance
	end
	if inspection.Status ~= "Ready" and not (force and inspection.Forceable) then
		error(inspection.Message or inspection.Status, 0)
	end

	local instance = inspection.Instance :: Instance
	Tagging.tag({ instance }, entry.SourceId)
	PendingTags.remove(plugin, entry.Id)
	return instance
end

return Tagging
