--!strict
--[[
	The Orchestra Desk: the plugin's panel during a playtest, for mixing by ear while the game runs. A dock widget with
	its own toolbar button (the edit-mode toolbar isn't shown in a playtest).

	Everything it changes is live only: it lasts until the playtest stops.
]]

local Players = game:GetService("Players")
local RunService = game:GetService("RunService")

local Fusion = require(script.Parent.DevPackages.Fusion)
local Palette = require(script.Palette)
local Taps = require(script.Taps)
local State = require(script.State)
local Locate = require(script.Locate)
local ChannelStrip = require(script.Components.ChannelStrip)
local InsideView = require(script.Components.InsideView)
local Dependencies = require(script.Parent.Dependencies)
local volume = Dependencies.volume
local ids = Dependencies.ids
local TestHooks = require(script.Parent.TestHooks)
local PendingTags = require(script.Parent.PendingTags)
local Orphans = require(script.Parent.Orphans)
local Sources = require(script.Parent.Orchestra.Sources)
local paths = require(script.Parent.Util.paths)

local Children = Fusion.Children
local Child = Fusion.Child
local OnEvent = Fusion.OnEvent

type Scope = Fusion.Scope<typeof(Fusion)>

local OPEN_SETTING = "Orchestra_DeskOpen"

-- Strips sit this far apart; paging moves by whole strips
local STRIP_GAP = 10
local STRIP_STEP = Palette.StripWidth + STRIP_GAP
-- The left panel's width
local PANEL_WIDTH = 132

local function Desk(plugin: Plugin, bridge: State.Bridge): () -> ()
	local scope = Fusion.scoped(Fusion)
	local colors = Palette.Colors

	local widget = plugin:CreateDockWidgetPluginGuiAsync(
		"OrchestraDesk",
		DockWidgetPluginGuiInfo.new(Enum.InitialDockState.Float, false, false, 1100, 560, 640, 480)
	)
	widget.Name = "OrchestraDesk"
	widget.Title = "Orchestra Desk"
	widget.ZIndexBehavior = Enum.ZIndexBehavior.Sibling
	table.insert(scope, widget)

	local toolbar = plugin:CreateToolbar("Orchestra Desk")
	local button = toolbar:CreateButton("OrchestraDesk", "Mix the running game on the Orchestra Desk", "", "Desk")
	button.ClickableWhenViewportHidden = true
	button.Click:Connect(function()
		widget.Enabled = not widget.Enabled
	end)
	table.insert(
		scope,
		widget:GetPropertyChangedSignal("Enabled"):Connect(function()
			button:SetActive(widget.Enabled)
			plugin:SetSetting(OPEN_SETTING, widget.Enabled)
		end)
	)

	local taps = Taps.new()
	table.insert(scope, function()
		taps:Destroy()
	end)

	local state = State(scope, bridge)

	-- Locate: marks a source's streams in the 3D view. `locating` is what's marked, for the keys that light up
	local locate = Locate.new(state.Streams)
	local locating = scope:Value(nil :: Locate.Target?)
	table.insert(
		scope,
		locate:OnChanged(function(target)
			locating:set(target)
		end)
	)
	table.insert(scope, function()
		locate:Destroy()
	end)

	-- Fader drags. While dragging, the mouse position is read from the widget every frame, so the fader follows
	-- smoothly whether or not move events arrive. A transparent layer covers the widget during the drag to catch the
	-- release anywhere; the track catches it too, and losing focus ends it.
	local dragMove: ((number) -> ())? = nil
	local dragEnd: (() -> ())? = nil
	local dragLoop: RBXScriptConnection? = nil
	local dragging = scope:Value(false)
	local scroller: ScrollingFrame? = nil

	local function stopDrag()
		local finish = dragEnd
		dragMove, dragEnd = nil, nil
		if dragLoop then
			dragLoop:Disconnect()
			dragLoop = nil
		end
		dragging:set(false)
		if finish then
			finish()
		end
	end

	local drag = {
		begin = function(startY: number, onMove: (number) -> (), onEnd: () -> ())
			stopDrag()
			dragMove, dragEnd = onMove, onEnd
			dragging:set(true)
			-- `startY` comes from mouseY too, so this is 0 unless the mouse moved before the drag began
			local origin = widget:GetRelativeMousePosition().Y - startY
			dragLoop = RunService.Heartbeat:Connect(function()
				local move = dragMove
				if move then
					move(widget:GetRelativeMousePosition().Y - origin)
				end
			end)
		end,
		mouseY = function(): number
			return widget:GetRelativeMousePosition().Y
		end,
		mouseX = function(): number
			return widget:GetRelativeMousePosition().X
		end,
		beginPoint = function(onMove: (number, number) -> (), onEnd: () -> ())
			stopDrag()
			local lastX, lastY = nil :: number?, nil :: number?
			dragMove, dragEnd = function() end, onEnd
			dragging:set(true)
			dragLoop = RunService.Heartbeat:Connect(function()
				if not dragMove then
					return
				end
				local mouse = widget:GetRelativeMousePosition()
				if mouse.X ~= lastX or mouse.Y ~= lastY then
					lastX, lastY = mouse.X, mouse.Y
					onMove(mouse.X, mouse.Y)
				end
			end)
		end,
		finish = stopDrag,
		hover = function(over: boolean)
			if scroller then
				scroller.ScrollingEnabled = not over
			end
		end,
	}
	table.insert(scope, widget.WindowFocusReleased:Connect(stopDrag))
	table.insert(scope, stopDrag)

	-- A reading that follows a tap on whatever instance `source()` returns (it may appear later, after Start)
	local function readingOf(innerScope: Scope, source: () -> Instance?): Fusion.Value<Taps.Reading>
		local reading = innerScope:Value({ Rms = -math.huge, Peak = -math.huge, PeakLit = false } :: Taps.Reading)
		local stop: (() -> ())? = nil
		local function attach()
			local instance = source()
			if instance and not stop then
				stop = taps:listen(instance, function(value)
					reading:set(value)
				end)
			end
		end
		attach()
		local retry = task.spawn(function()
			while not stop do
				task.wait(0.5)
				attach()
			end
		end)
		table.insert(innerScope, function()
			task.cancel(retry)
			if stop then
				stop()
			end
		end)
		return reading
	end

	-- A reading that follows a tap point that can move (a source's meter moves to its channel once adopted)
	local function readingFollowing(innerScope: Scope, tap: Fusion.StateObject<Instance>): Fusion.Value<Taps.Reading>
		local reading = innerScope:Value({ Rms = -math.huge, Peak = -math.huge, PeakLit = false } :: Taps.Reading)
		local stop: (() -> ())? = nil
		local function attach()
			if stop then
				stop()
			end
			stop = taps:listen(Fusion.peek(tap), function(value)
				reading:set(value)
			end)
		end
		attach()
		table.insert(innerScope, innerScope:Observer(tap):onChange(attach))
		table.insert(innerScope, function()
			if stop then
				stop()
			end
		end)
		return reading
	end

	-- One reading for several taps (every stream of a source): power summed, the highest peak, Pk if any stream lights it
	local function readingOfMany(
		innerScope: Scope,
		tapPoints: { Fusion.StateObject<Instance> }
	): Fusion.Value<Taps.Reading>
		local reading = innerScope:Value({ Rms = -math.huge, Peak = -math.huge, PeakLit = false } :: Taps.Reading)
		local latest: { [number]: Taps.Reading } = {}
		local stops: { [number]: () -> () } = {}
		for index, tap in tapPoints do
			local function attach()
				if stops[index] then
					stops[index]()
				end
				stops[index] = taps:listen(Fusion.peek(tap), function(value)
					latest[index] = value
				end)
			end
			attach()
			table.insert(innerScope, innerScope:Observer(tap):onChange(attach))
		end
		table.insert(
			innerScope,
			RunService.Heartbeat:Connect(function()
				local power, peak, lit = 0, -math.huge, false
				for _, value in latest do
					if value.Rms > -math.huge then
						power += 10 ^ (value.Rms / 10)
					end
					peak = math.max(peak, value.Peak)
					lit = lit or value.PeakLit
				end
				reading:set({
					Rms = if power > 0 then 10 * math.log10(power) else -math.huge,
					Peak = peak,
					PeakLit = lit,
				})
			end)
		)
		table.insert(innerScope, function()
			for _, stop in stops do
				stop()
			end
		end)
		return reading
	end

	-- What's selected (a bus, Main, or a source's stream), which mix the Inputs view shows (nil: all buses), and what
	-- the scribble strips' middle line shows
	local selected = scope:Value(nil :: any)
	local mix = scope:Value(nil :: string?)

	-- Where the desk is: Home is every bus; a mix is the sources in one bus. Going to either closes the inside view
	local function openMix(bus: string?)
		selected:set(nil)
		mix:set(bus)
	end
	local displayMode = scope:Value("Name")

	local function busIndex(bus: string): number
		return table.find(Fusion.peek(state.BusNames), bus) or 1
	end

	-- Mono or stereo per source, once measured
	local detectedChannels: { [Instance]: Fusion.Value<string?> } = {}

	-- The sources feeding the selected mix, keyed by their stream so strips survive a refresh
	local sourceRoots = scope:Value({} :: { Instance })
	local sourceInfo: { [Instance]: any } = {}
	local function refreshSources()
		local bus = Fusion.peek(mix)
		if not bus then
			if #Fusion.peek(sourceRoots) > 0 then
				sourceRoots:set({})
			end
			return
		end
		local ok, list = pcall(bridge.call, bridge, "GetSources", bus)
		if not ok then
			warn("Orchestra desk: " .. tostring(list))
			return
		end
		local roots = {}
		local idChanged = false
		for _, source in list do
			local before = sourceInfo[source.Root]
			if before and before.SourceId ~= source.SourceId then
				idChanged = true
			end
			sourceInfo[source.Root] = source
			table.insert(roots, source.Root)
		end
		local current = Fusion.peek(sourceRoots)
		local same = #current == #roots and not idChanged
		if same then
			for index, root in roots do
				if current[index] ~= root then
					same = false
					break
				end
			end
		end
		if not same then
			sourceRoots:set(roots)
		end
	end
	table.insert(scope, scope:Observer(mix):onChange(refreshSources))
	-- What this playtest saw, for Review's list of IDs no sound carries (see Orphans): every source ID that had a live
	-- stream, and where each preset's module is in edit mode
	local seenIds: { [string]: boolean } = {}
	local lastRecord = ""
	local function recordPlaytest()
		local ok, list = pcall(bridge.call, bridge, "GetSourceIds")
		if ok then
			for _, id in list do
				seenIds[id] = true
			end
		end
		local engineState = Fusion.peek(state.Engine)
		local player = Players.LocalPlayer
		local presets = {}
		for _, preset in (engineState and engineState.Presets) or {} do
			if preset.Source then
				table.insert(presets, {
					Name = preset.Name,
					Path = paths.toEdit(preset.Source, if player then player.Name else ""),
				})
			end
		end
		local seen = {}
		for id in seenIds do
			table.insert(seen, id)
		end
		table.sort(seen)
		local key = table.concat(seen, ",") .. "|" .. #presets
		if key ~= lastRecord then
			lastRecord = key
			Orphans.save(plugin, {
				Place = { PlaceId = game.PlaceId, Name = game.Name },
				At = os.time(),
				Seen = seen,
				Presets = presets,
			})
		end
	end

	local sourceLoop = task.spawn(function()
		while true do
			task.wait(2)
			refreshSources()
			recordPlaytest()
		end
	end)
	table.insert(scope, function()
		task.cancel(sourceLoop)
	end)

	local function faderText(decibels: number): string
		return volume.FormatDecibels(decibels, "dB", -80)
	end

	local function masterStrip(innerScope: Scope, key: string, index: number, total: number)
		local isMain = key == state.MainKey
		local color = if isMain then Palette.MainColor else Palette.BusColor(index)
		local decibels = state.FaderDecibels(key)
		local flags = state.Flags(innerScope, key)
		return ChannelStrip(innerScope, {
			Scribble = {
				Number = if isMain then "MAIN" else string.format("BUS %02d", index),
				Name = key,
				Line = innerScope:Computed(function(use)
					local mode = use(displayMode)
					if mode == "Level" then
						return faderText(use(decibels))
					elseif mode == "Source" then
						return if isMain then "Master" else "MixBus:" .. key
					end
					return if isMain then string.format("%d buses", total) else "Bus"
				end),
				Destination = if isMain then "→ OUTPUT" else "→ MAIN",
				Badges = { "ST" },
				Color = color,
				Changed = false,
			},
			Reading = readingOf(innerScope, function()
				return state.MeterSource(key)
			end),
			Decibels = decibels,
			OnFader = function(value)
				state.SetFader(key, value)
			end,
			Drag = drag,
			Muted = innerScope:Computed(function(use)
				return use(flags).Muted
			end),
			Soloed = innerScope:Computed(function(use)
				return use(flags).Soloed
			end),
			SoloMuted = innerScope:Computed(function(use)
				return use(flags).SoloMuted
			end),
			Selected = innerScope:Computed(function(use)
				return use(selected) == key
			end),
			OnMute = function()
				state.ToggleMute(key)
			end,
			OnSolo = if isMain
				then nil
				else function()
					state.ToggleSolo(key)
				end,
			OnSelect = function()
				selected:set(if Fusion.peek(selected) == key then nil else key)
			end,
			FxLabel = "FX",
			-- A bus's scribble opens its sources; Main's goes home, where every bus is
			OnScribble = function()
				openMix(if isMain then nil else key)
			end,
			HeldBy = state.HeldBy(innerScope, key),
			Master = true,
			LayoutOrder = if isMain then 1000 else index,
		})
	end

	-- The Inputs view's strips: one per source ID (every stream of a tagged sound), one per untagged source
	type Entry = { Key: any, Roots: { Instance }, Streams: number, Space: string }
	local function entriesOf(roots: { Instance }): { Entry }
		local list: { Entry } = {}
		local byId: { [string]: Entry } = {}
		local counted: { [Instance]: boolean } = {}
		for _, root in roots do
			local info = sourceInfo[root]
			local id = info and info.SourceId
			if id then
				local entry: Entry = byId[id] or { Key = id, Roots = {}, Streams = 0, Space = info.Space }
				if not byId[id] then
					byId[id] = entry
					table.insert(list, entry)
				end
				table.insert(entry.Roots, root)
				-- A tagged emitter fed by several players is still one stream
				local stream = info.Tagged or root
				if not counted[stream] then
					counted[stream] = true
					entry.Streams += 1
				end
				if info.Space == "3D" then
					entry.Space = "3D"
				end
			else
				table.insert(
					list,
					{ Key = root, Roots = { root }, Streams = 1, Space = if info then info.Space else "2D" }
				)
			end
		end
		return list
	end

	-- What the desk calls a source ID: the name a preset gives it, or the ID's own name
	local function sourceName(use: Fusion.Use, id: string): string
		local engineState = use(state.Engine)
		local gain = engineState and engineState.Mix and engineState.Mix.Sources and engineState.Mix.Sources[id]
		return (gain and gain.Name) or string.match(id, "^(.-)%-") or id
	end

	local function idStrip(innerScope: Scope, entry: Entry, bus: string, index: number)
		local id = entry.Key :: string
		local decibels = state.FaderDecibels(id)
		local flags = state.Flags(innerScope, id)
		local color = Palette.BusColor(busIndex(bus))
		local name = innerScope:Computed(function(use)
			return sourceName(use, id)
		end)
		local tapPoints = {}
		for _, root in entry.Roots do
			table.insert(tapPoints, state.SourceTap(innerScope, root))
		end
		return ChannelStrip(innerScope, {
			Scribble = {
				Number = string.format("%s %02d", string.upper(string.sub(bus, 1, 2)), index),
				Name = name,
				Line = innerScope:Computed(function(use)
					local mode = use(displayMode)
					if mode == "Level" then
						return faderText(use(decibels))
					elseif mode == "Source" then
						return id
					end
					return string.format(
						"%d %s · %s",
						entry.Streams,
						if entry.Streams == 1 then "stream" else "streams",
						entry.Space
					)
				end),
				Destination = "→ " .. string.upper(bus),
				Badges = { "×" .. entry.Streams, entry.Space },
				Color = color,
				Changed = false,
			},
			Reading = readingOfMany(innerScope, tapPoints),
			Decibels = decibels,
			OnFader = function(value)
				state.SetFader(id, value)
			end,
			Drag = drag,
			Muted = innerScope:Computed(function(use)
				return use(flags).Muted
			end),
			Soloed = innerScope:Computed(function(use)
				return use(flags).Soloed
			end),
			SoloMuted = innerScope:Computed(function(use)
				return use(flags).SoloMuted
			end),
			Selected = innerScope:Computed(function(use)
				return use(selected) == id
			end),
			OnMute = function()
				state.ToggleMute(id)
			end,
			OnSolo = function()
				state.ToggleSolo(id)
			end,
			OnSelect = function()
				selected:set(if Fusion.peek(selected) == id then nil else id)
			end,
			FxLabel = "FX",
			OnLocate = if entry.Space == "3D"
				then function()
					locate:Toggle({ Id = id, Name = Fusion.peek(name), Color = color })
				end
				else nil,
			Locating = innerScope:Computed(function(use)
				local target = use(locating)
				return target ~= nil and target.Id == id and target.StreamId == nil
			end),
			HeldBy = state.HeldBy(innerScope, id),
			LayoutOrder = index,
		})
	end

	local function sourceStrip(innerScope: Scope, root: Instance, bus: string, index: number)
		local info = sourceInfo[root]
		-- Unity until the source is a channel; its first fader move, mute, solo or insert makes it one
		local decibels = state.SourceDecibels(root)
		local flags = state.Flags(innerScope, root)
		-- Mono or stereo: measured once it plays (see Taps.detectChannels); until then the channel's declared value,
		-- or "—" for a source that isn't a channel yet
		local detectedValue = detectedChannels[root]
		if not detectedValue then
			detectedValue = scope:Value(nil :: string?)
			detectedChannels[root] = detectedValue
		end
		local detected = detectedValue :: Fusion.Value<string?>
		if Fusion.peek(detected) == nil then
			local stop: (() -> ())? = nil
			local function listen()
				stop = taps:detectChannels(root, function(result)
					stop = nil
					if result then
						detected:set(result)
					else
						-- Not enough signal yet: try again in a moment
						task.delay(5, function()
							if Fusion.peek(detected) == nil and root.Parent and stop == nil then
								listen()
							end
						end)
					end
				end)
			end
			listen()
			table.insert(innerScope, function()
				if stop then
					stop()
				end
				stop = nil
			end)
		end
		local channelCount = innerScope:Computed(function(use)
			local measured = use(detected)
			if measured then
				return if measured == "Stereo" then "ST" else "M"
			end
			for _, channel in use(state.Desk).Channels do
				if channel.Root == root then
					return if channel.Channels == "Stereo" then "ST" else "M"
				end
			end
			return "—"
		end)
		return ChannelStrip(innerScope, {
			Scribble = {
				Number = string.format("%s %02d", string.upper(string.sub(bus, 1, 2)), index),
				Name = info.Name,
				Line = innerScope:Computed(function(use)
					local mode = use(displayMode)
					if mode == "Level" then
						return faderText(use(decibels))
					elseif mode == "Source" then
						return info.Asset or info.Path
					end
					return info.Kind .. " · " .. info.Space
				end),
				Destination = "→ " .. string.upper(bus),
				Badges = innerScope:Computed(function(use)
					return { use(channelCount), info.Space }
				end),
				Color = Palette.BusColor(busIndex(bus)),
				Changed = false,
			},
			Reading = readingFollowing(innerScope, state.SourceTap(innerScope, root)),
			Decibels = decibels,
			OnFader = function(value)
				state.SetSourceFader(root, bus, info.Name, value)
			end,
			Drag = drag,
			Muted = innerScope:Computed(function(use)
				return use(flags).Muted
			end),
			Soloed = innerScope:Computed(function(use)
				return use(flags).Soloed
			end),
			SoloMuted = innerScope:Computed(function(use)
				return use(flags).SoloMuted
			end),
			Selected = innerScope:Computed(function(use)
				return use(selected) == root
			end),
			OnMute = function()
				state.ToggleMute(root, bus, info.Name)
			end,
			OnSolo = function()
				state.ToggleSolo(root, bus, info.Name)
			end,
			OnSelect = function()
				selected:set(if Fusion.peek(selected) == root then nil else root)
			end,
			FxLabel = "FX",
			LayoutOrder = index,
		})
	end

	-- The strips that scroll: the sources in a mix, or every bus under "All buses"
	local scrolledStrips = scope:Computed(function(use, innerScope: Scope): Fusion.Child
		local names = use(state.BusNames)
		local bus = use(mix)
		local children = {}

		if not bus then
			for index, name in names do
				table.insert(children, masterStrip(innerScope, name, index, #names))
			end
			return children
		end

		local roots = use(sourceRoots)
		for index, entry in entriesOf(roots) do
			if typeof(entry.Key) == "string" then
				table.insert(children, idStrip(innerScope, entry, bus, index))
			else
				table.insert(children, sourceStrip(innerScope, entry.Key, bus, index))
			end
		end
		if #roots == 0 then
			table.insert(
				children,
				innerScope:New("TextLabel")({
					Name = "Empty",
					LayoutOrder = 1,
					BackgroundTransparency = 1,
					Size = UDim2.new(0, 260, 1, 0),
					Text = "Nothing feeds "
						.. bus
						.. ' right now. Sources show up here when an emitter with AudioInteractionGroup "'
						.. bus
						.. '" plays, or a stream is wired into the bus.',
					TextWrapped = true,
					FontFace = Palette.Fonts.Body,
					TextSize = 13,
					TextColor3 = colors.TextQuiet,
					TextXAlignment = Enum.TextXAlignment.Left,
				})
			)
		end
		return children
	end)

	--[[
		Assign ID: gives an untagged source a source ID, a new one or one already on its bus (it joins as a stream).
		It's tagged here, live, so the mix and the desk follow it straight away; and it's kept for edit mode (PendingTags),
		since the playtest's tag is lost at Stop. There, Review or Apply automatically puts it on the same sound.
	]]
	local registry = Sources.new() :: any
	local function assignId(root: Instance, joinId: string?): string
		local info = sourceInfo[root]
		local name = if info then info.Name else root.Name
		local id = joinId or registry:NewId(name)
		registry:Tag(root, id)

		local player = Players.LocalPlayer
		local playPath = paths.pathOf(root)
		if playPath then
			local editPath = paths.toEdit(playPath, if player then player.Name else "")
			PendingTags.put(plugin, PendingTags.entry(id, editPath, root.ClassName, name))
		end

		refreshSources()
		selected:set(id)
		return id
	end

	-- The open Player panel's actions, for the test hooks
	local playerControls: { [string]: any } = {}
	local viewControls: { [string]: any } = {}

	-- The AudioPlayers a strip's Player panel acts on, read when needed (streams come and go); nil when it has none
	local function playersFor(target: any): (() -> { AudioPlayer })?
		local function read(): { AudioPlayer }
			local list = {}
			if typeof(target) == "Instance" then
				if target:IsA("AudioPlayer") then
					table.insert(list, target)
				end
			elseif typeof(target) == "string" and ids.isValid(target) then
				for _, root in Fusion.peek(sourceRoots) do
					local info = sourceInfo[root]
					if info and info.SourceId == target and root:IsA("AudioPlayer") then
						table.insert(list, root :: AudioPlayer)
					end
				end
			end
			return list
		end
		if typeof(target) == "Instance" then
			return if target:IsA("AudioPlayer") then read else nil
		elseif typeof(target) == "string" and ids.isValid(target) then
			return read
		end
		return nil
	end

	-- The source IDs on the current mix, to join
	local function joinIds(): { { Id: string, Name: string } }
		local list = {}
		for _, entry in entriesOf(Fusion.peek(sourceRoots)) do
			if typeof(entry.Key) == "string" then
				table.insert(list, { Id = entry.Key, Name = sourceName(Fusion.peek :: any, entry.Key) })
			end
		end
		return list
	end

	-- The strips pinned on the right, always in view: the selected bus's master (in a mix), then Main
	local pinnedStrips = scope:Computed(function(use, innerScope: Scope): Fusion.Child
		local names = use(state.BusNames)
		local bus = use(mix)
		local children = {}
		if bus then
			table.insert(children, masterStrip(innerScope, bus, busIndex(bus), #names))
		end
		table.insert(children, masterStrip(innerScope, state.MainKey, #names + 1, #names))
		return children
	end)
	local pinnedWidth = scope:Computed(function(use): number
		local count = if use(mix) then 2 else 1
		return count * Palette.StripWidth + (count - 1) * STRIP_GAP
	end)

	-- How many strips the scrolling area holds, for the left panel
	local entryCount = scope:Computed(function(use): number
		return if use(mix) then #entriesOf(use(sourceRoots)) else #use(state.BusNames)
	end)

	-- Where the scrolling area is, and how wide, so the left panel can say what's on screen and page through it
	local canvasPosition = scope:Value(Vector2.zero)
	local viewSize = scope:Value(Vector2.zero)
	local paging = scope:Computed(function(use)
		local count = use(entryCount)
		local visible = math.max(1, math.floor((use(viewSize).X + STRIP_GAP) / STRIP_STEP))
		local first = math.clamp(math.floor(use(canvasPosition).X / STRIP_STEP + 0.5) + 1, 1, math.max(count, 1))
		local last = math.min(count, first + visible - 1)
		local pages = math.max(1, math.ceil(count / visible))
		-- The last screen shows the last strips in full, so it can start mid-page: it's still the last page
		local page = if last >= count then pages else math.clamp(math.floor((first - 1) / visible) + 1, 1, pages)
		return { Count = count, Visible = visible, First = first, Last = last, Page = page, Pages = pages }
	end)

	-- Scrolls so `first` is the leftmost strip, snapped to strip edges
	local function showFrom(first: number)
		local strips = scroller
		if not strips then
			return
		end
		local maxScroll = math.max(0, strips.AbsoluteCanvasSize.X - strips.AbsoluteWindowSize.X)
		strips.CanvasPosition = Vector2.new(math.clamp((first - 1) * STRIP_STEP, 0, maxScroll), 0)
	end
	local function turnPage(direction: number)
		local current = Fusion.peek(paging)
		local first = current.First + direction * current.Visible
		showFrom(math.clamp(first, 1, math.max(1, current.Count - current.Visible + 1)))
	end
	-- A new mix starts on its first page
	table.insert(
		scope,
		scope:Observer(mix):onChange(function()
			showFrom(1)
		end)
	)

	-- Inside the selected strip: that strip on the left, its signal flow and inserts on the right. Built when the
	-- selection changes, not on every mix change, so a drag inside it isn't interrupted
	local inside = scope:Computed(function(use, innerScope: Scope): Fusion.Child?
		local target = use(selected)
		if target == nil then
			return nil
		end
		local names = Fusion.peek(state.BusNames)
		local strip, kind, name, bus, color
		if typeof(target) == "string" and ids.isValid(target) then
			bus = Fusion.peek(mix)
			if not bus then
				return nil
			end
			local entries = entriesOf(Fusion.peek(sourceRoots))
			local found: Entry = { Key = target, Roots = {}, Streams = 0, Space = "2D" }
			local index = 1
			for position, entry in entries do
				if entry.Key == target then
					found, index = entry, position
				end
			end
			strip = idStrip(innerScope, found, bus, index)
			color = Palette.BusColor(busIndex(bus))
			-- Read once: following the engine here would rebuild the view on every mix change
			kind, name = "Source", sourceName(Fusion.peek :: any, target)
		elseif typeof(target) == "Instance" then
			local info = sourceInfo[target]
			bus = Fusion.peek(mix)
			if not info or not bus then
				return nil
			end
			local index = table.find(Fusion.peek(sourceRoots), target) or 1
			strip = sourceStrip(innerScope, target, bus, index)
			kind, name, color = "Channel", info.Name, Palette.BusColor(busIndex(bus))
		elseif target == state.MainKey then
			strip = masterStrip(innerScope, target, #names + 1, #names)
			kind, name, color = "Main", "Main", Palette.MainColor
		else
			strip = masterStrip(innerScope, target, busIndex(target), #names)
			kind, name, color = "Bus", target, Palette.BusColor(busIndex(target))
		end
		return {
			strip :: any,
			InsideView(innerScope, {
				State = state,
				Taps = taps,
				Drag = drag,
				Target = target,
				Kind = kind :: any,
				Name = name,
				Bus = bus,
				Color = color,
				Locate = locate,
				Locating = locating,
				OnAssignId = if kind == "Channel"
					then function(joinId: string?)
						assignId(target, joinId)
					end
					else nil,
				JoinIds = if kind == "Channel" then joinIds() else nil,
				Players = playersFor(target),
				PlayerControls = playerControls,
				ViewControls = viewControls,
				OnBack = function()
					selected:set(nil)
				end,
			}),
		}
	end)

	-- A key in the header's key rows
	local function headerKey(
		innerScope: Scope,
		text: string,
		active: Fusion.StateObject<boolean>,
		order: number,
		onActivated: () -> (),
		swatch: Color3?
	)
		return innerScope:New("TextButton")({
			Name = text,
			LayoutOrder = order,
			AutoButtonColor = false,
			AutomaticSize = Enum.AutomaticSize.X,
			Size = UDim2.fromOffset(0, 32),
			BackgroundColor3 = innerScope:Computed(function(use)
				return if use(active) then colors.SelectFill else colors.Key
			end),
			Text = (if swatch then "    " else "") .. text,
			FontFace = Palette.Fonts.Bold,
			TextSize = 12,
			TextColor3 = innerScope:Computed(function(use)
				return if use(active) then colors.SelectText else colors.TextSoft
			end),
			[OnEvent("Activated")] = onActivated,
			[Children] = Child({
				innerScope:New("UICorner")({ CornerRadius = UDim.new(0, 5) }),
				innerScope:New("UIPadding")({ PaddingLeft = UDim.new(0, 10), PaddingRight = UDim.new(0, 10) }),
				innerScope:New("UIStroke")({
					ApplyStrokeMode = Enum.ApplyStrokeMode.Border,
					Color = innerScope:Computed(function(use)
						return if use(active) then colors.Select else colors.KeyBorder
					end),
				}),
				if swatch
					then innerScope:New("Frame")({
						Name = "Swatch",
						AnchorPoint = Vector2.new(0, 0.5),
						Position = UDim2.fromScale(0, 0.5),
						Size = UDim2.fromOffset(10, 10),
						BackgroundColor3 = swatch,
						[Children] = innerScope:New("UICorner")({ CornerRadius = UDim.new(0, 2) }),
					}) :: any
					else nil,
			}),
		})
	end

	-- The left panel: the mix, how many strips it has, which are on screen, and keys to page through them
	local function bankPanel(innerScope: Scope)
		local function pageKey(text: string, direction: number, enabled: Fusion.StateObject<boolean>, order: number)
			return innerScope:New("TextButton")({
				Name = if direction < 0 then "Previous" else "Next",
				LayoutOrder = order,
				AutoButtonColor = false,
				Size = UDim2.new(0.5, -3, 0, 36),
				BackgroundColor3 = colors.Key,
				Text = text,
				FontFace = Palette.Fonts.Bold,
				TextSize = 16,
				TextColor3 = innerScope:Computed(function(use)
					return if use(enabled) then colors.Text else colors.TextDim
				end),
				[OnEvent("Activated")] = function()
					if Fusion.peek(enabled) then
						turnPage(direction)
					end
				end,
				[Children] = Child({
					innerScope:New("UICorner")({ CornerRadius = UDim.new(0, 5) }),
					innerScope:New("UIStroke")({
						ApplyStrokeMode = Enum.ApplyStrokeMode.Border,
						Color = colors.KeyBorder,
						Transparency = innerScope:Computed(function(use)
							return if use(enabled) then 0 else 0.6
						end),
					}),
				}),
			})
		end

		local function line(text: Fusion.UsedAs<string>, size: number, font: Font, color: Color3, order: number)
			return innerScope:New("TextLabel")({
				LayoutOrder = order,
				BackgroundTransparency = 1,
				Size = UDim2.new(1, 0, 0, size + 6),
				Text = text,
				FontFace = font,
				TextSize = size,
				TextColor3 = color,
				TextXAlignment = Enum.TextXAlignment.Left,
				TextTruncate = Enum.TextTruncate.AtEnd,
			})
		end

		local noun = innerScope:Computed(function(use)
			local count = use(entryCount)
			if use(mix) then
				return if count == 1 then "source" else "sources"
			end
			return if count == 1 then "bus" else "buses"
		end)

		return innerScope:New("Frame")({
			Name = "Bank",
			Size = UDim2.new(0, PANEL_WIDTH, 1, 0),
			BackgroundColor3 = colors.Bar,
			[Children] = Child({
				innerScope:New("UICorner")({ CornerRadius = UDim.new(0, 8) }),
				innerScope:New("UIStroke")({ Color = colors.Line }),
				innerScope:New("UIPadding")({
					PaddingTop = UDim.new(0, 12),
					PaddingBottom = UDim.new(0, 12),
					PaddingLeft = UDim.new(0, 12),
					PaddingRight = UDim.new(0, 12),
				}),
				innerScope:New("UIListLayout")({ Padding = UDim.new(0, 4), SortOrder = Enum.SortOrder.LayoutOrder }),

				line("MIX", 11, Palette.Fonts.Bold, colors.TextQuiet, 1),
				line(
					innerScope:Computed(function(use)
						return use(mix) or "All buses"
					end),
					15,
					Palette.Fonts.Bold,
					colors.Text,
					2
				),
				innerScope:New("Frame")({ LayoutOrder = 3, BackgroundTransparency = 1, Size = UDim2.new(1, 0, 0, 6) }),
				line(
					innerScope:Computed(function(use)
						return tostring(use(entryCount))
					end),
					34,
					Palette.Fonts.Bold,
					colors.Text,
					4
				),
				line(noun, 13, Palette.Fonts.Body, colors.TextSoft, 5),
				innerScope:New("Frame")({ LayoutOrder = 6, BackgroundTransparency = 1, Size = UDim2.new(1, 0, 0, 10) }),
				line(
					innerScope:Computed(function(use)
						local current = use(paging)
						if current.Count == 0 then
							return "Nothing to show"
						end
						return string.format("Showing %d–%d", current.First, current.Last)
					end),
					12,
					Palette.Fonts.Mono,
					colors.TextSoft,
					7
				),
				line(
					innerScope:Computed(function(use)
						local current = use(paging)
						return string.format("Page %d of %d", current.Page, current.Pages)
					end),
					12,
					Palette.Fonts.Mono,
					colors.TextQuiet,
					8
				),
				innerScope:New("Frame")({ LayoutOrder = 9, BackgroundTransparency = 1, Size = UDim2.new(1, 0, 0, 6) }),
				innerScope:New("Frame")({
					Name = "PageKeys",
					LayoutOrder = 10,
					BackgroundTransparency = 1,
					Size = UDim2.new(1, 0, 0, 36),
					[Children] = Child({
						innerScope:New("UIListLayout")({
							FillDirection = Enum.FillDirection.Horizontal,
							Padding = UDim.new(0, 6),
							SortOrder = Enum.SortOrder.LayoutOrder,
						}),
						pageKey(
							"‹",
							-1,
							innerScope:Computed(function(use)
								return use(paging).First > 1
							end),
							1
						),
						pageKey(
							"›",
							1,
							innerScope:Computed(function(use)
								local current = use(paging)
								return current.Last < current.Count
							end),
							2
						),
					}),
				}),
			}),
		})
	end

	local mixKeys = scope:Computed(function(use, innerScope: Scope): Fusion.Child
		local names = use(state.BusNames)
		local keys = {
			-- Home: every bus, nothing open inside
			headerKey(
				innerScope,
				"Home",
				innerScope:Computed(function(inner)
					return inner(mix) == nil and inner(selected) == nil
				end),
				0,
				function()
					openMix(nil)
				end
			),
		}
		for index, name in names do
			table.insert(
				keys,
				headerKey(
					innerScope,
					name,
					innerScope:Computed(function(inner)
						return inner(mix) == name
					end),
					index,
					function()
						openMix(name)
					end,
					Palette.BusColor(index)
				)
			)
		end
		return keys
	end)

	local modeKeys = {}
	for index, mode in { "Name", "Level", "Source" } do
		table.insert(
			modeKeys,
			headerKey(
				scope,
				mode,
				scope:Computed(function(use)
					return use(displayMode) == mode
				end),
				index,
				function()
					displayMode:set(mode)
				end
			)
		)
	end

	scope:Hydrate(widget)({
		[Children] = Child({
			scope:New("Frame")({
				Name = "Desk",
				Size = UDim2.fromScale(1, 1),
				BackgroundColor3 = colors.Ground,
				BorderSizePixel = 0,
				[Children] = Child({
					scope:New("Frame")({
						Name = "Header",
						Size = UDim2.new(1, 0, 0, 48),
						BackgroundColor3 = colors.Bar,
						BorderSizePixel = 0,
						[Children] = Child({
							scope:New("UIPadding")({ PaddingLeft = UDim.new(0, 16), PaddingRight = UDim.new(0, 16) }),
							scope:New("UIListLayout")({
								FillDirection = Enum.FillDirection.Horizontal,
								VerticalAlignment = Enum.VerticalAlignment.Center,
								Padding = UDim.new(0, 6),
								SortOrder = Enum.SortOrder.LayoutOrder,
							}),
							scope:New("TextLabel")({
								Name = "Title",
								LayoutOrder = 0,
								BackgroundTransparency = 1,
								Size = UDim2.fromOffset(110, 32),
								Text = "Mix",
								FontFace = Palette.Fonts.Bold,
								TextSize = 11,
								TextColor3 = colors.TextQuiet,
								TextXAlignment = Enum.TextXAlignment.Left,
							}),
							scope:New("Frame")({
								Name = "MixKeys",
								LayoutOrder = 1,
								BackgroundTransparency = 1,
								AutomaticSize = Enum.AutomaticSize.X,
								Size = UDim2.fromOffset(0, 32),
								[Children] = Child({
									scope:New("UIListLayout")({
										FillDirection = Enum.FillDirection.Horizontal,
										Padding = UDim.new(0, 6),
										SortOrder = Enum.SortOrder.LayoutOrder,
									}),
									mixKeys,
								}),
							}),
							scope:New("Frame")({
								Name = "Spacer",
								LayoutOrder = 2,
								BackgroundTransparency = 1,
								Size = UDim2.fromOffset(24, 32),
							}),
							scope:New("Frame")({
								Name = "ModeKeys",
								LayoutOrder = 3,
								BackgroundTransparency = 1,
								AutomaticSize = Enum.AutomaticSize.X,
								Size = UDim2.fromOffset(0, 32),
								[Children] = Child({
									scope:New("UIListLayout")({
										FillDirection = Enum.FillDirection.Horizontal,
										Padding = UDim.new(0, 4),
										SortOrder = Enum.SortOrder.LayoutOrder,
									}),
									modeKeys,
								}),
							}),
							scope:New("TextLabel")({
								Name = "Status",
								LayoutOrder = 4,
								BackgroundTransparency = 1,
								Size = UDim2.fromOffset(220, 32),
								Text = scope:Computed(function(use)
									-- What the engine last refused wins for a few seconds
									local notice = use(state.Notice)
									if notice then
										return "⚠ " .. notice
									end
									local editing = use(state.Target)
									return if editing
										then "Editing " .. editing .. " · live only"
										else "Waiting for Orchestra"
								end),
								FontFace = Palette.Fonts.Body,
								TextSize = 12,
								TextColor3 = scope:Computed(function(use)
									return if use(state.Notice) then colors.Changed else colors.TextQuiet
								end),
								TextXAlignment = Enum.TextXAlignment.Right,
								TextTruncate = Enum.TextTruncate.AtEnd,
							}),
						}),
					}),
					scope:New("Frame")({
						Name = "InsideArea",
						Position = UDim2.fromOffset(0, 48),
						Size = UDim2.new(1, 0, 1, -48),
						BackgroundTransparency = 1,
						Visible = scope:Computed(function(use)
							return use(selected) ~= nil
						end),
						[Children] = Child({
							scope:New("UIPadding")({
								PaddingTop = UDim.new(0, 12),
								PaddingBottom = UDim.new(0, 12),
								PaddingLeft = UDim.new(0, 16),
								PaddingRight = UDim.new(0, 16),
							}),
							scope:New("UIListLayout")({
								FillDirection = Enum.FillDirection.Horizontal,
								Padding = UDim.new(0, 12),
								SortOrder = Enum.SortOrder.LayoutOrder,
							}),
							inside,
						}),
					}),
					scope:New("Frame")({
						Name = "Body",
						Visible = scope:Computed(function(use)
							return use(selected) == nil
						end),
						Position = UDim2.fromOffset(0, 48),
						Size = UDim2.new(1, 0, 1, -48),
						BackgroundTransparency = 1,
						[Children] = Child({
							scope:New("UIPadding")({
								PaddingTop = UDim.new(0, 12),
								PaddingBottom = UDim.new(0, 12),
								PaddingLeft = UDim.new(0, 16),
								PaddingRight = UDim.new(0, 16),
							}),

							-- What's in this mix, what's on screen, and page keys
							bankPanel(scope),

							scope:New("ScrollingFrame")({
								Name = "Strips",
								Position = UDim2.fromOffset(PANEL_WIDTH + 12, 0),
								Size = scope:Computed(function(use)
									return UDim2.new(1, -(PANEL_WIDTH + 12 + use(pinnedWidth) + 13), 1, 0)
								end),
								BackgroundTransparency = 1,
								BorderSizePixel = 0,
								CanvasSize = UDim2.new(),
								AutomaticCanvasSize = Enum.AutomaticSize.X,
								ScrollingDirection = Enum.ScrollingDirection.X,
								ScrollBarThickness = 6,
								ScrollBarImageColor3 = colors.KeyBorder,
								[Fusion.Out("CanvasPosition")] = canvasPosition,
								-- AbsoluteSize, not AbsoluteWindowSize: only AbsoluteSize reports its changes
								[Fusion.Out("AbsoluteSize")] = viewSize,
								[Children] = Child({
									scope:New("UIListLayout")({
										FillDirection = Enum.FillDirection.Horizontal,
										Padding = UDim.new(0, STRIP_GAP),
										SortOrder = Enum.SortOrder.LayoutOrder,
									}),
									scrolledStrips,
								}),
							}),

							-- Pinned on the right: the bus master in a mix, and Main, always
							scope:New("Frame")({
								Name = "Pinned",
								AnchorPoint = Vector2.new(1, 0),
								Position = UDim2.fromScale(1, 0),
								Size = scope:Computed(function(use)
									return UDim2.new(0, use(pinnedWidth) + 13, 1, 0)
								end),
								BackgroundTransparency = 1,
								[Children] = Child({
									scope:New("Frame")({
										Name = "Divider",
										Size = UDim2.new(0, 1, 1, -6),
										BackgroundColor3 = colors.Line,
										BorderSizePixel = 0,
									}),
									scope:New("Frame")({
										Name = "Masters",
										Position = UDim2.fromOffset(13, 0),
										Size = UDim2.new(1, -13, 1, 0),
										BackgroundTransparency = 1,
										[Children] = Child({
											scope:New("UIListLayout")({
												FillDirection = Enum.FillDirection.Horizontal,
												Padding = UDim.new(0, STRIP_GAP),
												SortOrder = Enum.SortOrder.LayoutOrder,
											}),
											pinnedStrips,
										}),
									}),
								}),
							}),
						}),
					}),

					-- The drag layer, on top of everything while a fader is dragged
					scope:New("TextButton")({
						Name = "DragLayer",
						Size = UDim2.fromScale(1, 1),
						BackgroundTransparency = 1,
						Text = "",
						AutoButtonColor = false,
						ZIndex = 100,
						Visible = dragging,
						[OnEvent("InputEnded")] = function(input: InputObject)
							if input.UserInputType == Enum.UserInputType.MouseButton1 then
								stopDrag()
							end
						end,
						[OnEvent("MouseButton1Up")] = stopDrag,
					}),
				}),
			}),
		}),
	})

	-- Drives the desk the way its controls do, for testing without clicking
	table.insert(
		scope,
		TestHooks("Desk", {
			SetFader = function(key: string, decibels: number)
				state.SetFader(key, decibels)
				return true
			end,
			Fader = function(key: string)
				return Fusion.peek(state.FaderDecibels(key))
			end,
			Mute = function(target: any)
				local bus = Fusion.peek(mix)
				local info = typeof(target) == "Instance" and sourceInfo[target]
				state.ToggleMute(target, bus, info and info.Name)
				return Fusion.peek(state.Desk)
			end,
			Solo = function(target: any)
				local bus = Fusion.peek(mix)
				local info = typeof(target) == "Instance" and sourceInfo[target]
				state.ToggleSolo(target, bus, info and info.Name)
				return Fusion.peek(state.Desk)
			end,
			-- A source on the current mix, by name: moves its fader as a drag would
			SetSourceFader = function(name: string, decibels: number)
				for _, root in Fusion.peek(sourceRoots) do
					if sourceInfo[root].Name == name then
						state.SetSourceFader(root, Fusion.peek(mix) :: string, name, decibels)
						return true
					end
				end
				error("No source " .. name, 0)
			end,
			Channels = function(name: string)
				for root, value in detectedChannels do
					local info = sourceInfo[root]
					if info and info.Name == name then
						return Fusion.peek(value)
					end
				end
				return nil
			end,
			SourceRoot = function(name: string)
				for _, root in Fusion.peek(sourceRoots) do
					if sourceInfo[root].Name == name then
						return root
					end
				end
				return nil
			end,
			-- Opens a strip's Inside view: a bus name, "Main", or a source on the current mix by name
			Select = function(name: string?)
				if name == nil then
					selected:set(nil)
					return true
				end
				for _, root in Fusion.peek(sourceRoots) do
					if sourceInfo[root].Name == name then
						selected:set(root)
						return true
					end
				end
				selected:set(name)
				return true
			end,
			Inserts = function()
				local target = Fusion.peek(selected)
				local list = {}
				for _, insert in Fusion.peek(state.InsertsOf(scope, target)) do
					table.insert(list, insert.Id .. ":" .. insert.Effect)
				end
				return list
			end,
			AddInsert = function(effect: string)
				local target = Fusion.peek(selected)
				local existing = {}
				for _, insert in Fusion.peek(state.InsertsOf(scope, target)) do
					table.insert(existing, insert.Id)
				end
				local info = typeof(target) == "Instance" and sourceInfo[target]
				return state.AddInsert(target, effect, existing, Fusion.peek(mix), info and info.Name)
			end,
			SetInsertProp = function(id: string, prop: string, value: any)
				state.SetInsertProp(Fusion.peek(selected), id, prop, value)
				return true
			end,
			RemoveInsert = function(id: string)
				state.RemoveInsert(Fusion.peek(selected), id)
				return true
			end,
			-- Assign ID on a source by name: a new ID, or joins `joinId`. Returns the ID
			AssignId = function(name: string, joinId: string?)
				for _, root in Fusion.peek(sourceRoots) do
					if sourceInfo[root].Name == name and not sourceInfo[root].SourceId then
						return assignId(root, joinId)
					end
				end
				error("No untagged source called " .. name, 0)
			end,
			-- The Inputs view's strips: a source ID or a source's name, and how many streams each stands for
			Entries = function()
				local list = {}
				for _, entry in entriesOf(Fusion.peek(sourceRoots)) do
					local key = if typeof(entry.Key) == "string" then entry.Key else sourceInfo[entry.Key].Name
					table.insert(
						list,
						{ Key = key, Streams = entry.Streams, Roots = #entry.Roots, Space = entry.Space }
					)
				end
				return list
			end,
			-- Locates every stream of a source ID, or one stream; nil turns it off. Returns how many streams are marked
			Locate = function(id: string?, streamId: string?)
				if id then
					locate:Set({ Id = id, StreamId = streamId, Name = id, Color = colors.Locate })
				else
					locate:Set(nil)
				end
				return locate:Count()
			end,
			Paging = function()
				return Fusion.peek(paging)
			end,
			-- The open Player panel: an action (Start, Play, Pause, Stop, Loop, SetRegion, SetAssets, Next) or Read
			PlayerControl = function(action: string, ...: any)
				local control = playerControls[action]
					or error("No Player panel action " .. action .. "; open one first", 0)
				return control(...)
			end,
			-- Opens a view inside the selected strip: "Player", "Streams", or an insert's Id
			Show = function(view: string)
				local name = if view == "Player" then "\0player" elseif view == "Streams" then "\0streams" else view
				local show = viewControls.Show or error("Nothing is open inside; Select a strip first", 0)
				show(name)
				task.wait()
				return true
			end,
			-- Clicks a master strip's scribble: a bus name, or "Main"
			Scribble = function(key: string)
				openMix(if key == state.MainKey then nil else key)
				task.wait()
				return { Mix = Fusion.peek(mix), Selected = Fusion.peek(selected) }
			end,
			TurnPage = function(direction: number)
				turnPage(direction)
				task.wait()
				return Fusion.peek(paging)
			end,
			-- As the mix keys do (nil: Home)
			Mix = function(bus: string?)
				openMix(bus)
				task.wait()
				local names = {}
				for _, root in Fusion.peek(sourceRoots) do
					local info = sourceInfo[root]
					table.insert(names, info.Name .. " (" .. info.Kind .. ", " .. info.Space .. ")")
				end
				return names
			end,
			Open = function()
				widget.Enabled = true
				return true
			end,
		})
	)

	-- The strip row, whose scrolling pauses while the mouse is over a fader
	scroller = widget:FindFirstChild("Strips", true) :: ScrollingFrame?

	if plugin:GetSetting(OPEN_SETTING) == true then
		widget.Enabled = true
	end
	button:SetActive(widget.Enabled)

	return function()
		Fusion.doCleanup(scope)
	end
end

return Desk
