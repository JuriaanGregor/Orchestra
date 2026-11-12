--!strict
--[[
	The Orchestra Studio plugin. Studio runs one instance of it per DataModel:

	- Edit: the Review view, where scenes stored during playtests are published into their preset modules
	- Client (a playtest): the Orchestra Desk, for mixing the running game live; and the capture side, which stores
	  scenes from the running mix through the Studio bridge (Store and Store As are reached through the test hooks)
	- Server: nothing

	See docs/design/capture-flow.md.
]]

local RunService = game:GetService("RunService")

-- Required directly, not through Dependencies, so its types come along
local Fusion = require(script.DevPackages.Fusion)

local Capture = require(script.Capture)
local PendingStores = require(script.PendingStores)
local PublishHistory = require(script.PublishHistory)
local Publish = require(script.Publish)
local TestHooks = require(script.TestHooks)
local Theme = require(script.UI.Theme)
local ReviewView = require(script.UI.ReviewView)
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
	})

	plugin.Unloading:Connect(function()
		running = false
		stopWatching()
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
