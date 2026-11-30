--!strict
--[[
	The Orchestra Studio plugin. Studio runs one instance of it per DataModel:

	- Edit: the Review view, where scenes stored during playtests are published into their preset modules, and source
	  IDs assigned during playtests are applied; and the Sources panel, the place's source IDs (docs/design/source-ids.md)
	- Client (a playtest): the Orchestra Desk, for mixing the running game live; and the capture side, which stores
	  scenes from the running mix through the Studio bridge (Store and Store As are reached through the test hooks)
	- Server: nothing

	See docs/design/capture-flow.md.
]]

local RunService = game:GetService("RunService")
local Selection = game:GetService("Selection")

-- Required directly, not through Dependencies, so its types come along
local Fusion = require(script.DevPackages.Fusion)

local Capture = require(script.Capture)
local PendingStores = require(script.PendingStores)
local PendingTags = require(script.PendingTags)
local Orphans = require(script.Orphans)
local Tagging = require(script.Tagging)
local paths = require(script.Util.paths)
local tagging = require(script.Util.tagging)
local PublishHistory = require(script.PublishHistory)
local Publish = require(script.Publish)
local TestHooks = require(script.TestHooks)
local Theme = require(script.UI.Theme)
local ReviewView = require(script.UI.ReviewView)
local SourcesView = require(script.UI.SourcesView)
local Desk = require(script.Desk)

local Children = Fusion.Children

local context = if not RunService:IsRunning() then "Edit" elseif RunService:IsClient() then "Client" else "Server"

local function describe(entry: PendingStores.Entry)
	local inspection = Publish.inspect(entry)
	return {
		Id = entry.Id,
		Preset = entry.Preset,
		Kind = entry.Kind,
		ModulePath = entry.ModulePath,
		Status = inspection.Status,
		Message = inspection.Message,
		Rows = inspection.Rows,
	}
end

-- An entry by Id or preset name, in this place
local function findEntry(key: string): PendingStores.Entry
	for _, entry in PendingStores.load(plugin) do
		if (entry.Id == key or entry.Preset == key) and PendingStores.isThisPlace(entry) then
			return entry
		end
	end
	error("No pending store " .. key, 0)
end

local function startEdit()
	local scope = Fusion.scoped(Fusion)
	local theme = Theme(scope)

	local entries = scope:Value(PendingStores.load(plugin))
	local revision = scope:Value(0)
	local notice = scope:Value(nil :: string?)

	local stopWatching = PendingStores.watch(plugin, function(list)
		entries:set(list)
	end)

	-- Source IDs from playtests: listed in Review, and in Apply mode put on their sounds as they arrive. Ones that
	-- can't be applied (the game creates the sound, a name is shared, ...) stay in Review
	local tags = scope:Value(PendingTags.load(plugin))
	local mode = scope:Value(PendingTags.mode(plugin) :: PendingTags.Mode)
	local function applyArrived(list: { PendingTags.Entry })
		if Fusion.peek(mode) ~= "Apply" then
			return
		end
		local applied = {}
		for _, entry in list do
			if PendingTags.isThisPlace(entry) then
				local status = Tagging.inspect(entry).Status
				if (status == "Ready" or status == "Done") and pcall(Tagging.apply, plugin, entry) then
					table.insert(applied, entry.SourceId)
				end
			end
		end
		if #applied > 0 then
			notice:set("Applied " .. table.concat(applied, ", ") .. " from the playtest.")
		end
	end
	local stopWatchingTags = PendingTags.watch(plugin, function(list)
		applyArrived(list)
		tags:set(PendingTags.load(plugin))
	end)

	local widget = plugin:CreateDockWidgetPluginGuiAsync(
		"OrchestraReview",
		DockWidgetPluginGuiInfo.new(Enum.InitialDockState.Right, false, false, 380, 520, 300, 240)
	)
	widget.Name = "OrchestraReview"
	widget.Title = "Orchestra · Review"

	-- Modules can change under the entries (edits, sync): look again every few seconds while the view is open
	local running = true
	task.spawn(function()
		while running do
			task.wait(2)
			if widget.Enabled then
				revision:set(Fusion.peek(revision) + 1)
			end
		end
	end)

	local function publish(entry: PendingStores.Entry, force: boolean)
		local ok, result = pcall(Publish.publish, plugin, entry, force)
		if ok then
			notice:set(string.format("Published %s into %s.", entry.Preset, (result :: ModuleScript):GetFullName()))
		else
			notice:set(string.format("Couldn't publish %s: %s", entry.Preset, tostring(result)))
		end
		entries:set(PendingStores.load(plugin))
	end

	local function publishAll()
		local published, skipped = 0, 0
		for _, entry in PendingStores.load(plugin) do
			if not PendingStores.isThisPlace(entry) then
				continue
			end
			if Publish.inspect(entry).Status == "Ready" and pcall(Publish.publish, plugin, entry, false) then
				published += 1
			else
				skipped += 1
			end
		end
		notice:set(
			if skipped > 0
				then string.format("Published %d. %d need a look first.", published, skipped)
				else string.format("Published %d.", published)
		)
		entries:set(PendingStores.load(plugin))
	end

	scope:Hydrate(widget)({
		[Children] = ReviewView(scope, {
			Theme = theme,
			Entries = entries,
			Revision = revision,
			Notice = notice,
			OnPublish = publish,
			OnDiscard = function(entry)
				Publish.discard(plugin, entry)
				notice:set(string.format("Discarded %s.", entry.Preset))
				entries:set(PendingStores.load(plugin))
			end,
			OnPublishAll = publishAll,
			Tags = tags,
			-- Source IDs presets set that no sound may carry; read again with the place
			Orphans = scope:Computed(function(use)
				use(revision)
				local taggedIds = {}
				for _, group in Tagging.list() do
					taggedIds[group.Id] = true
				end
				return Orphans.find(Orphans.load(plugin), taggedIds, paths.find, Publish.read)
			end),
			OnApplyTag = function(entry, force)
				local ok, result = pcall(Tagging.apply, plugin, entry, force)
				if ok then
					notice:set(string.format("Tagged %s with %s.", (result :: Instance):GetFullName(), entry.SourceId))
				else
					notice:set(string.format("Couldn't apply %s: %s", entry.SourceId, tostring(result)))
				end
				tags:set(PendingTags.load(plugin))
			end,
			OnDiscardTag = function(entry)
				PendingTags.remove(plugin, entry.Id)
				notice:set(string.format("Discarded %s.", entry.SourceId))
				tags:set(PendingTags.load(plugin))
			end,
		}),
	})

	-- The Sources panel: the place's source IDs, and tagging the selection
	local sourcesWidget = plugin:CreateDockWidgetPluginGuiAsync(
		"OrchestraSources",
		DockWidgetPluginGuiInfo.new(Enum.InitialDockState.Right, false, false, 420, 520, 320, 240)
	)
	sourcesWidget.Name = "OrchestraSources"
	sourcesWidget.Title = "Orchestra · Sources"

	local tagged = scope:Value(Tagging.list())
	local selectedCount = scope:Value(0)
	local sourcesNotice = scope:Value(nil :: string?)
	local function readTagged()
		tagged:set(Tagging.list())
	end
	local function readSelection()
		local count = 0
		for _, instance in Selection:Get() do
			if tagging.isTaggable(instance.ClassName) then
				count += 1
			end
		end
		selectedCount:set(count)
	end
	readSelection()
	table.insert(scope, Selection.SelectionChanged:Connect(readSelection))
	-- Tags change outside the panel too (undo, another plugin, the playtest's Apply): read them again while it's open
	task.spawn(function()
		while running do
			task.wait(1)
			if sourcesWidget.Enabled then
				readTagged()
			end
		end
	end)

	local function tagSelection(id: string?)
		local ok, result, count = pcall(Tagging.tag, Selection:Get(), id)
		if ok then
			sourcesNotice:set(string.format("Tagged %d with %s.", count, result))
		else
			sourcesNotice:set(tostring(result))
		end
		readTagged()
	end

	scope:Hydrate(sourcesWidget)({
		[Children] = SourcesView(scope, {
			Theme = theme,
			Tagged = tagged,
			Selected = selectedCount,
			Mode = mode,
			Notice = sourcesNotice,
			OnTag = tagSelection,
			OnSelect = function(instances)
				Selection:Set(instances)
			end,
			OnUntag = function(instances)
				local count = Tagging.untag(instances)
				sourcesNotice:set(string.format("Took the ID off %d.", count))
				readTagged()
			end,
			OnNewId = function(instance)
				local ok, result = pcall(function()
					return (Tagging.tag({ instance }, nil))
				end)
				if ok then
					sourcesNotice:set(
						string.format("%s has its own ID now: %s.", instance:GetFullName(), tostring(result))
					)
				else
					sourcesNotice:set(tostring(result))
				end
				readTagged()
			end,
			OnSetMode = function(newMode)
				PendingTags.setMode(plugin, newMode)
				mode:set(newMode)
				if newMode == "Apply" then
					applyArrived(PendingTags.load(plugin))
					tags:set(PendingTags.load(plugin))
				end
			end,
		}),
	})

	local toolbar = plugin:CreateToolbar("Orchestra")
	local button = toolbar:CreateButton(
		"OrchestraReview",
		"Review the scenes stored during playtests, and publish them into their preset modules",
		"",
		"Review"
	)
	button.ClickableWhenViewportHidden = true
	button:SetActive(widget.Enabled)

	button.Click:Connect(function()
		widget.Enabled = not widget.Enabled
	end)
	widget:GetPropertyChangedSignal("Enabled"):Connect(function()
		button:SetActive(widget.Enabled)
	end)

	local sourcesButton = toolbar:CreateButton(
		"OrchestraSources",
		"The place's source IDs: tag sounds so the mix finds them again after streaming and respawns",
		"",
		"Sources"
	)
	sourcesButton.ClickableWhenViewportHidden = true
	sourcesButton:SetActive(sourcesWidget.Enabled)
	sourcesButton.Click:Connect(function()
		sourcesWidget.Enabled = not sourcesWidget.Enabled
		if sourcesWidget.Enabled then
			readTagged()
		end
	end)
	sourcesWidget:GetPropertyChangedSignal("Enabled"):Connect(function()
		sourcesButton:SetActive(sourcesWidget.Enabled)
	end)

	local stopHooks = TestHooks("Edit", {
		Pending = function()
			local list = {}
			for _, entry in PendingStores.load(plugin) do
				table.insert(list, describe(entry))
			end
			return list
		end,
		Publish = function(key: string, force: boolean?)
			local module = Publish.publish(plugin, findEntry(key), force)
			entries:set(PendingStores.load(plugin))
			return module:GetFullName()
		end,
		Published = function()
			local list = {}
			for _, record in PublishHistory.forThisPlace(plugin) do
				local canUndo, reason = Publish.canUndo(record)
				table.insert(list, { Id = record.Id, Preset = record.Preset, CanUndo = canUndo, Reason = reason })
			end
			return list
		end,
		Undo = function(key: string)
			for _, record in PublishHistory.forThisPlace(plugin) do
				if record.Id == key or record.Preset == key then
					Publish.undo(plugin, record)
					entries:set(PendingStores.load(plugin))
					return true
				end
			end
			error("No publish to undo for " .. key, 0)
		end,
		Discard = function(key: string)
			Publish.discard(plugin, findEntry(key))
			entries:set(PendingStores.load(plugin))
			return true
		end,
		Show = function()
			widget.Enabled = true
			return true
		end,
		-- Source IDs: paths are lists of names from below `game`
		Sources = function()
			local list = {}
			for _, group in Tagging.list() do
				local streams = {}
				for _, stream in group.Streams do
					table.insert(
						streams,
						{ StreamId = stream.StreamId, Path = stream.Instance:GetFullName(), Odd = stream.Odd }
					)
				end
				table.insert(list, { Id = group.Id, Name = group.Name, Streams = streams, Mixed = group.Mixed })
			end
			return list
		end,
		Tag = function(instancePaths: { { string } }, id: string?)
			local instances = {}
			for _, path in instancePaths do
				table.insert(instances, paths.find(path) or error("Nothing at " .. paths.format(path), 0))
			end
			local sourceId, count = Tagging.tag(instances, id)
			readTagged()
			return { Id = sourceId, Count = count }
		end,
		Untag = function(instancePaths: { { string } })
			local instances = {}
			for _, path in instancePaths do
				table.insert(instances, paths.find(path) or error("Nothing at " .. paths.format(path), 0))
			end
			local count = Tagging.untag(instances)
			readTagged()
			return count
		end,
		Orphans = function()
			local taggedIds = {}
			for _, group in Tagging.list() do
				taggedIds[group.Id] = true
			end
			return Orphans.find(Orphans.load(plugin), taggedIds, paths.find, Publish.read)
		end,
		PendingTags = function()
			local list = {}
			for _, entry in PendingTags.load(plugin) do
				local inspection = Tagging.inspect(entry)
				table.insert(list, {
					Id = entry.Id,
					SourceId = entry.SourceId,
					Path = paths.format(entry.Path),
					Status = inspection.Status,
					Message = inspection.Message,
					CodeLine = inspection.CodeLine,
				})
			end
			return list
		end,
		ApplyTag = function(key: string, force: boolean?)
			for _, entry in PendingTags.load(plugin) do
				if entry.Id == key or entry.SourceId == key then
					local instance = Tagging.apply(plugin, entry, force)
					tags:set(PendingTags.load(plugin))
					return instance:GetFullName()
				end
			end
			error("No pending source ID " .. key, 0)
		end,
		DiscardTag = function(key: string)
			for _, entry in PendingTags.load(plugin) do
				if entry.Id == key or entry.SourceId == key then
					PendingTags.remove(plugin, entry.Id)
					tags:set(PendingTags.load(plugin))
					return true
				end
			end
			error("No pending source ID " .. key, 0)
		end,
		Mode = function(newMode: PendingTags.Mode?)
			if newMode then
				PendingTags.setMode(plugin, newMode)
				mode:set(newMode)
			end
			return PendingTags.mode(plugin)
		end,
		ShowSources = function()
			sourcesWidget.Enabled = true
			readTagged()
			return true
		end,
	})

	plugin.Unloading:Connect(function()
		running = false
		stopWatching()
		stopWatchingTags()
		stopHooks()
		Fusion.doCleanup(scope)
	end)
end

local function startClient()
	local capture = Capture.new(plugin)

	-- The desk, once Orchestra has started in this playtest
	task.spawn(function()
		local ok, result = pcall(Desk, plugin, capture :: any)
		if ok then
			plugin.Unloading:Connect(result)
		else
			warn("Orchestra desk didn't start: " .. tostring(result))
		end
	end)

	local stopHooks = TestHooks("Client", {
		Store = function()
			return capture:store()
		end,
		StoreAs = function(name: string, options: Capture.StoreAsOptions?)
			return capture:storeAs(name, options)
		end,
		Call = function(command: string, ...: any)
			return capture:call(command, ...)
		end,
	})

	plugin.Unloading:Connect(stopHooks)
end

if context == "Edit" then
	startEdit()
elseif context == "Client" then
	startClient()
end
