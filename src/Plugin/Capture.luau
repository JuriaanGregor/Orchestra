--!strict
--[[
	The playtest side: talks to the running engine through the Studio bridge, and turns Store / Store As into pending
	stores for the edit-mode plugin to publish.

	- Store writes the edit target as it is now. Its module is found by the path the bridge reports, mapped back to
	  edit mode, and its source is hashed so Publish can tell if the module changed in the meantime.
	- Store As registers a new preset or snapshot, and queues a new module next to the target's: a snapshot goes in
	  a `Snapshots` folder when there is one. Then it makes the new preset audible (pushes the snapshot, or makes it
	  the device's active preset), recalls the target, and goes on editing the new preset. Storing that one again
	  updates its queued module.
]]

local HttpService = game:GetService("HttpService")
local Players = game:GetService("Players")
local SoundService = game:GetService("SoundService")

local PendingStores = require(script.Parent.PendingStores)
local paths = require(script.Parent.Util.paths)
local hash = require(script.Parent.Util.hash)

local SNAPSHOTS_FOLDER = "Snapshots"

export type StoreAsOptions = {
	-- A device preset for this device type; leave out for a snapshot
	Device: ("Mobile" | "Desktop" | "Console")?,
	-- The preset it extends; leave out to keep only the edits (a snapshot)
	Extends: string?,
	-- The snapshot's priority when it's pushed, default 0
	Priority: number?,
}

local Capture = {}
Capture.__index = Capture

function Capture.new(plugin: Plugin)
	local self = setmetatable({}, Capture)
	self._plugin = plugin
	return self
end

-- The bridge, waiting a little for Orchestra:Start in case the game is still loading
function Capture._bridge(_self: any): BindableFunction
	local mixes = SoundService:WaitForChild("Mixes", 5)
	local bridge = mixes and mixes:WaitForChild("OrchestraBridge", 5)
	if not bridge then
		error("Orchestra isn't running in this playtest, or this Orchestra version has no Studio bridge", 0)
	end
	return bridge :: BindableFunction
end

function Capture.call(self: any, command: string, ...: any): any
	local response = self:_bridge():Invoke(command, ...)
	if typeof(response) ~= "table" then
		error("The Studio bridge gave no answer", 0)
	end
	if not response.Ok then
		error(tostring(response.Error), 0)
	end
	return response.Result
end

function Capture._presetOf(_self: any, state: any, name: string): any
	for _, preset in state.Presets do
		if preset.Name == name then
			return preset
		end
	end
	return nil
end

function Capture._playerName(_self: any): string
	local player = Players.LocalPlayer
	return if player then player.Name else ""
end

--[=[
	Stores the edit target and queues it for Publish. Returns the pending entry.
]=]
function Capture.store(self: any): PendingStores.Entry
	local state = self:call("GetState")
	local session = state.Session
	if not session then
		error("Nothing is being edited", 0)
	end

	local target = session.Target
	local definition = self:call("Store")

	-- A preset Store As made this playtest has no module yet: update its queued one
	local queued = PendingStores.find(self._plugin, target)
	if queued and queued.Kind == "New" then
		local entry = table.clone(queued)
		entry.Definition = definition
		entry.StoredAt = os.time()
		PendingStores.put(self._plugin, entry)
		return entry
	end

	local preset = self:_presetOf(state, target)
	if not preset or not preset.Source then
		error(string.format("'%s' was registered in code, not from a module, so it can't be published", target), 0)
	end

	local module = paths.find(preset.Source)
	if not module or not module:IsA("ModuleScript") then
		error(string.format("Can't find the module '%s' was registered from", target), 0)
	end

	local entry: PendingStores.Entry = {
		Id = HttpService:GenerateGUID(false),
		Preset = target,
		Kind = "Update",
		ModulePath = paths.toEdit(preset.Source, self:_playerName()),
		SourceHash = hash((module :: ModuleScript).Source),
		Definition = definition,
		Place = PendingStores.place(),
		StoredAt = os.time(),
	}
	PendingStores.put(self._plugin, entry)

	return entry
end

-- Where a new preset's module goes: next to the target's, or in a Snapshots folder for a snapshot
function Capture._folderFor(self: any, state: any, target: string, snapshot: boolean): { string }
	local queued = PendingStores.find(self._plugin, target)
	local targetPath: { string }?
	if queued and queued.Kind == "New" then
		targetPath = queued.ModulePath
	else
		local preset = self:_presetOf(state, target)
		targetPath = if preset and preset.Source then paths.toEdit(preset.Source, self:_playerName()) else nil
	end

	if not targetPath then
		error(string.format("'%s' has no module, so there's no folder to put the new one in", target), 0)
	end

	local folder = table.move(targetPath, 1, #targetPath - 1, 1, {})
	local inSnapshots = folder[#folder] == SNAPSHOTS_FOLDER

	if snapshot then
		if not inSnapshots then
			-- Use a Snapshots folder next to the target's module when the playtest has one
			local runtimeFolder = self:_presetOf(state, target)
			local source = runtimeFolder and runtimeFolder.Source
			local parent = if source then paths.find(table.move(source, 1, #source - 1, 1, {})) else nil
			if parent and parent:FindFirstChild(SNAPSHOTS_FOLDER) then
				table.insert(folder, SNAPSHOTS_FOLDER)
			end
		end
	elseif inSnapshots then
		table.remove(folder)
	end

	return folder
end

--[=[
	Stores the edits as a new preset named `name` and queues a new module for it. Then the new preset is made
	audible, and editing moves on to it. Returns the pending entry.
]=]
function Capture.storeAs(self: any, name: string, options: StoreAsOptions?): PendingStores.Entry
	local state = self:call("GetState")
	local session = state.Session
	if not session then
		error("Nothing is being edited", 0)
	end

	local target = session.Target
	local isSnapshot = not (options and options.Device)
	local folder = self:_folderFor(state, target, isSnapshot)

	local definition = self:call("StoreAs", name, {
		Device = options and options.Device,
		Extends = options and options.Extends,
	})

	local modulePath = table.clone(folder)
	table.insert(modulePath, name)

	local entry: PendingStores.Entry = {
		Id = HttpService:GenerateGUID(false),
		Preset = name,
		Kind = "New",
		ModulePath = modulePath,
		SourceHash = nil,
		Definition = definition,
		Place = PendingStores.place(),
		StoredAt = os.time(),
	}
	PendingStores.put(self._plugin, entry)

	-- Hear the new preset instead of the target's live edits, and keep editing it
	self:call("Recall")
	if isSnapshot then
		self:call("Push", name, options and options.Priority or 0)
	elseif options and options.Device == state.Platform then
		self:call("SetDevicePreset", state.Platform, name)
	end

	local after = self:call("GetState")
	if table.find(after.Mix.Layers, name) then
		self:call("BeginEdit", name)
	end

	return entry
end

return Capture
