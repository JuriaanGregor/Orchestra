--!strict
--[[
	The Player panel: the AudioPlayer at the start of a source's layer. What it plays (one asset, or a playlist that
	picks the next one each play, for variance), the transport, looping, and the loop region on a timeline.

	For a source ID it acts on every stream at once, like the strip's fader; it reads back from the first stream. Live
	only, like the rest of the desk: the game sets the real content through the SDK (AudioPlayer:SetContent).

	- Start plays from the start (the loop start while looping); Play carries on; Pause keeps the position; Stop
	  rewinds, and a playlist moves on to its next asset
	- The timeline shows the asset's waveform when Roblox gives one. Drag the loop handles, or scroll the From and To
	  boxes to nudge them; click the bar to move the playhead
]]

local RunService = game:GetService("RunService")

local Fusion = require(script.Parent.Parent.Parent.DevPackages.Fusion)
local Palette = require(script.Parent.Parent.Palette)
local Fader = require(script.Parent.Fader)

local Dependencies = require(script.Parent.Parent.Parent.Dependencies)
local playlist = Dependencies.playlist
local waveShape = require(script.Parent.Parent.Parent.Util.waveform)

local Children = Fusion.Children
local Child = Fusion.Child
local OnEvent = Fusion.OnEvent
local peek = Fusion.peek

type Scope = Fusion.Scope<typeof(Fusion)>

export type Props = {
	State: any,
	Drag: Fader.Drag,
	Name: string,
	Color: Color3,
	-- The players it acts on, read when needed: streams come and go
	Players: () -> { AudioPlayer },
	-- Filled with the panel's actions, for the desk's test hooks
	Controls: { [string]: any }?,
	LayoutOrder: number?,
}

-- The timeline: bars across the asset, the wave's height, the ruler under it, and each handle's grab area
local WAVE_BARS = 100
local BAR_GAP = 2
local WAVE_HEIGHT = 92
local RULER_HEIGHT = 18
local HANDLE_HIT = 14
-- The shortest loop, and how far one scroll nudges a loop edge, in seconds
local MIN_LOOP = 0.05
local NUDGE = 0.05
-- What a new AudioPlayer's loop region is: the whole asset
local WHOLE = NumberRange.new(0, 60000)

local MODE_NAMES = { Random = "Random", Shuffle = "Shuffle", Sequential = "In order" }

local function startOf(player: AudioPlayer): number
	local region = if player.Looping then player.LoopRegion else player.PlaybackRegion
	return math.max(region.Min, 0)
end

local function clock(seconds: number): string
	if seconds ~= seconds or seconds < 0 then
		seconds = 0
	end
	local minutes = math.floor(seconds / 60)
	return string.format("%d:%05.2f", minutes, seconds - minutes * 60)
end

local function PlayerPanel(scope: Scope, props: Props): Fusion.Child
	local colors = Palette.Colors

	-- What the first player is doing, read every frame; each value only notifies when it changes
	local playing = scope:Value(false)
	local position = scope:Value(0)
	local length = scope:Value(0)
	local looping = scope:Value(false)
	local region = scope:Value(WHOLE)
	local asset = scope:Value("")
	local assetsKey = scope:Value("")
	local mode = scope:Value("Random")
	local hasPlayer = scope:Value(false)

	local function first(): AudioPlayer?
		return props.Players()[1]
	end

	-- The assets it plays: its playlist, or its one asset
	local function assetsOf(player: AudioPlayer): { string }
		local list = playlist.decode(player:GetAttribute("OrchestraPlaylist"))
		if #list == 0 and player.Asset ~= "" then
			list = { player.Asset }
		end
		return list
	end

	table.insert(
		scope,
		RunService.Heartbeat:Connect(function()
			local player = first()
			hasPlayer:set(player ~= nil)
			if not player then
				return
			end
			playing:set(player.IsPlaying)
			position:set(player.TimePosition)
			length:set(player.TimeLength)
			looping:set(player.Looping)
			region:set(player.LoopRegion)
			asset:set(player.Asset)
			assetsKey:set(table.concat(assetsOf(player), "\n"))
			local current = player:GetAttribute("OrchestraPlaylistMode")
			mode:set(if playlist.isMode(current) then current else "Random")
		end)
	)

	local function each(change: (AudioPlayer) -> ())
		for _, player in props.Players() do
			pcall(change, player)
		end
	end

	-- A key, fixed in size: it never shrinks to its text
	local function key(
		text: Fusion.UsedAs<string>,
		width: number,
		order: number,
		onActivated: () -> (),
		active: Fusion.UsedAs<boolean>?,
		activeColor: Color3?
	)
		local lit = active or false
		local litColor = activeColor or colors.SelectFill
		return scope:New("TextButton")({
			Name = typeof(text) == "string" and text or "Key",
			LayoutOrder = order,
			AutoButtonColor = false,
			Size = UDim2.fromOffset(width, 30),
			BackgroundColor3 = scope:Computed(function(use)
				return if use(lit) then litColor else colors.Key
			end),
			Text = text,
			FontFace = Palette.Fonts.Bold,
			TextSize = 12,
			TextColor3 = scope:Computed(function(use)
				return if use(lit) then colors.Text else colors.TextSoft
			end),
			[OnEvent("Activated")] = onActivated,
			[Children] = Child({
				scope:New("UICorner")({ CornerRadius = UDim.new(0, 5) }),
				scope:New("UIStroke")({
					ApplyStrokeMode = Enum.ApplyStrokeMode.Border,
					Color = scope:Computed(function(use)
						return if use(lit) then litColor else colors.KeyBorder
					end),
				}),
			}),
		})
	end

	local function label(text: Fusion.UsedAs<string>, order: number, color: Color3?, size: number?, width: UDim?)
		return scope:New("TextLabel")({
			LayoutOrder = order,
			BackgroundTransparency = 1,
			Size = UDim2.new(width or UDim.new(0, 0), UDim.new(0, (size or 12) + 8)),
			AutomaticSize = if width then Enum.AutomaticSize.None else Enum.AutomaticSize.X,
			Text = text,
			FontFace = Palette.Fonts.Body,
			TextSize = size or 12,
			TextColor3 = color or colors.TextSoft,
			TextXAlignment = Enum.TextXAlignment.Left,
			TextTruncate = Enum.TextTruncate.AtEnd,
		})
	end

	local function row(name: string, order: number, height: number, children: { any })
		return scope:New("Frame")({
			Name = name,
			LayoutOrder = order,
			BackgroundTransparency = 1,
			Size = UDim2.new(1, 0, 0, height),
			[Children] = Child({
				scope:New("UIListLayout")({
					FillDirection = Enum.FillDirection.Horizontal,
					VerticalAlignment = Enum.VerticalAlignment.Center,
					Padding = UDim.new(0, 6),
					SortOrder = Enum.SortOrder.LayoutOrder,
				}),
				children,
			}),
		})
	end

	---------------------------------------------------------------------
	-- Transport

	local function start()
		each(function(player)
			player.TimePosition = startOf(player)
			player:Play()
		end)
	end
	local function play()
		each(function(player)
			player:Play()
		end)
	end
	local function pause()
		each(function(player)
			-- An AudioPlayer's Stop keeps its position
			player:Stop()
		end)
	end
	local function stop()
		each(function(player)
			player:Stop()
			player.TimePosition = startOf(player)
		end)
		props.State.NextAsset(props.Players())
	end
	local function toggleLoop()
		local on = not peek(looping)
		each(function(player)
			player.Looping = on
		end)
	end

	local transport = row("Transport", 1, 30, {
		key("Start", 70, 1, start),
		key("Play", 70, 2, play, playing, colors.MeterNormal),
		key("Pause", 70, 3, pause),
		key("Stop", 70, 4, stop),
		key("Loop", 70, 5, toggleLoop, looping, colors.Select),
		label(
			scope:Computed(function(use)
				if not use(hasPlayer) then
					return "No AudioPlayer in this source"
				end
				local state = if use(playing) then "Playing" else "Stopped"
				return string.format(
					"%s · %s / %s · %s",
					state,
					clock(use(position)),
					clock(use(length)),
					if use(asset) ~= "" then use(asset) else "no asset"
				)
			end),
			6,
			colors.TextQuiet,
			12,
			UDim.new(1, -390)
		),
	})

	---------------------------------------------------------------------
	-- Timeline

	local timeline: Frame? = nil

	-- Seconds at a mouse X over the timeline
	local function timeAt(x: number): number
		local frame = timeline
		local total = peek(length)
		if not frame or total <= 0 then
			return 0
		end
		local fraction = math.clamp((x - frame.AbsolutePosition.X) / math.max(frame.AbsoluteSize.X, 1), 0, 1)
		return fraction * total
	end

	-- The loop region as shown: the whole asset when it's longer than the asset
	local shown = scope:Computed(function(use): { number }
		local total = use(length)
		local current = use(region)
		local from = math.clamp(current.Min, 0, math.max(total, 0))
		local to = math.clamp(current.Max, from, math.max(total, 0))
		return { from, to }
	end)
	local function shownFrom(use: Fusion.Use): number
		return use(shown)[1]
	end
	local function shownTo(use: Fusion.Use): number
		return use(shown)[2]
	end

	local function setRegion(from: number, to: number)
		local total = peek(length)
		if total <= 0 then
			return
		end
		from = math.clamp(from, 0, total - MIN_LOOP)
		to = math.clamp(to, from + MIN_LOOP, total)
		local value = if from <= 0 and to >= total then WHOLE else NumberRange.new(from, to)
		each(function(player)
			player.LoopRegion = value
		end)
		region:set(value)
	end

	local function fractionOf(seconds: number, use: Fusion.Use): number
		local total = use(length)
		return if total > 0 then math.clamp(seconds / total, 0, 1) else 0
	end

	-- The waveform: bar heights, read again when the asset or its length changes. Roblox may not give one
	local waveform = scope:Value({} :: { number })
	local waveNote = scope:Value("")
	local generation = 0
	table.insert(
		scope,
		scope
			:Observer(scope:Computed(function(use)
				return use(asset) .. "@" .. tostring(use(length))
			end))
			:onChange(function()
				generation += 1
				local mine = generation
				local player = first()
				local total = peek(length)
				waveform:set({})
				if not player or total <= 0 then
					waveNote:set("")
					return
				end
				waveNote:set("Reading the waveform…")
				task.spawn(function()
					local ok, samples = pcall(function()
						return player:GetWaveformAsync(NumberRange.new(0, total), WAVE_BARS)
					end)
					if mine ~= generation then
						return
					end
					if ok and typeof(samples) == "table" and #samples > 0 then
						waveform:set(waveShape.heights(samples))
						waveNote:set("")
					else
						waveNote:set("No waveform for this asset")
					end
				end)
			end)
	)

	-- Which bar the playhead is in: bars before it are played. Only changes when the playhead crosses a bar
	local playedBar = scope:Computed(function(use): number
		return math.floor(fractionOf(use(position), use) * WAVE_BARS)
	end)
	-- The loop region in bars, while looping; bars outside it are dimmer
	local loopBars = scope:Computed(function(use): { number }
		if not use(looping) then
			return { 0, WAVE_BARS }
		end
		return {
			math.floor(fractionOf(shownFrom(use), use) * WAVE_BARS),
			math.ceil(fractionOf(shownTo(use), use) * WAVE_BARS),
		}
	end)

	-- Rounded bars, mirrored round the middle, in solid colours: played ones in the strip's colour, the rest a light
	-- blend of it, and (while looping) the ones outside the loop darker still. A soft fade towards their tips
	local playedColor = props.Color
	local waitingColor = props.Color:Lerp(colors.TextSoft, 0.55):Lerp(colors.Strip, 0.35)
	local outsideColor = props.Color:Lerp(colors.Strip, 0.78)
	local tipFade = NumberSequence.new({
		NumberSequenceKeypoint.new(0, 0.35),
		NumberSequenceKeypoint.new(0.5, 0),
		NumberSequenceKeypoint.new(1, 0.35),
	})
	local bars = scope:Computed(function(use, innerScope: Scope): Fusion.Child
		local heights = use(waveform)
		local children = {}
		for index, height in heights do
			table.insert(
				children,
				innerScope:New("Frame")({
					Name = "Bar",
					BorderSizePixel = 0,
					AnchorPoint = Vector2.new(0, 0.5),
					Position = UDim2.fromScale((index - 1) / #heights, 0.5),
					Size = UDim2.new(1 / #heights, -BAR_GAP, height * 0.9, 0),
					BackgroundColor3 = innerScope:Computed(function(inner)
						local loop = inner(loopBars)
						if index <= loop[1] or index > loop[2] then
							return outsideColor
						end
						return if index <= inner(playedBar) then playedColor else waitingColor
					end),
					[Children] = Child({
						innerScope:New("UICorner")({ CornerRadius = UDim.new(0, 2) }),
						innerScope:New("UIGradient")({ Rotation = 90, Transparency = tipFade }),
					}),
				})
			)
		end
		return children
	end)

	-- Ticks under the wave, a handful for the asset's length
	local ruler = scope:Computed(function(use, innerScope: Scope): Fusion.Child
		local total = use(length)
		if total <= 0 then
			return {}
		end
		local step = waveShape.rulerStep(total)
		local children = {}
		local tick = 0
		while tick <= total + 1e-6 do
			local fraction = tick / total
			local text = if step < 1 then string.format("%.2f", tick) else clock(tick):gsub("%.%d+$", "")
			table.insert(
				children,
				innerScope:New("Frame")({
					Name = "Tick",
					BorderSizePixel = 0,
					Position = UDim2.fromScale(fraction, 0),
					Size = UDim2.fromOffset(1, 5),
					BackgroundColor3 = colors.TextDim,
				})
			)
			table.insert(
				children,
				innerScope:New("TextLabel")({
					Name = "TickLabel",
					BackgroundTransparency = 1,
					AnchorPoint = Vector2.new(if fraction > 0.97 then 1 else if fraction < 0.03 then 0 else 0.5, 0),
					Position = UDim2.new(fraction, 0, 0, 5),
					Size = UDim2.fromOffset(44, 12),
					Text = text,
					FontFace = Palette.Fonts.Mono,
					TextSize = 10,
					TextColor3 = colors.TextDim,
					TextXAlignment = if fraction > 0.97
						then Enum.TextXAlignment.Right
						elseif fraction < 0.03 then Enum.TextXAlignment.Left
						else Enum.TextXAlignment.Center,
				})
			)
			tick += step
		end
		return children
	end)

	-- A loop handle: a wide grab area, a thin line, a tab at the top, and its time under the wave
	local function handle(name: string, isStart: boolean)
		local seconds = scope:Computed(function(use)
			return if isStart then shownFrom(use) else shownTo(use)
		end)
		local tint = scope:Computed(function(use)
			return if use(looping) then colors.Select else colors.TextQuiet
		end)
		return scope:New("TextButton")({
			Name = name,
			ZIndex = 4,
			AutoButtonColor = false,
			Text = "",
			BackgroundTransparency = 1,
			AnchorPoint = Vector2.new(0.5, 0),
			Position = scope:Computed(function(use)
				return UDim2.fromScale(fractionOf(use(seconds), use), 0)
			end),
			Size = UDim2.new(0, HANDLE_HIT, 1, 0),
			Visible = scope:Computed(function(use)
				return use(length) > 0
			end),
			[OnEvent("MouseButton1Down")] = function()
				props.Drag.beginPoint(function(x: number)
					local at = timeAt(x)
					local current = peek(region)
					local from, to = math.max(current.Min, 0), math.min(current.Max, peek(length))
					if isStart then
						setRegion(at, to)
					else
						setRegion(from, at)
					end
				end, function() end)
			end,
			[Children] = Child({
				scope:New("Frame")({
					Name = "Line",
					BorderSizePixel = 0,
					AnchorPoint = Vector2.new(0.5, 0),
					Position = UDim2.fromScale(0.5, 0),
					Size = UDim2.new(0, 2, 1, 0),
					BackgroundColor3 = tint,
				}),
				scope:New("Frame")({
					Name = "Tab",
					BorderSizePixel = 0,
					AnchorPoint = Vector2.new(if isStart then 0 else 1, 0),
					Position = UDim2.fromScale(0.5, 0),
					Size = UDim2.fromOffset(10, 16),
					BackgroundColor3 = tint,
					[Children] = scope:New("UICorner")({ CornerRadius = UDim.new(0, 3) }),
				}),
			}),
		})
	end

	local timelineFrame = scope:New("Frame")({
		Name = "Timeline",
		LayoutOrder = 2,
		BackgroundTransparency = 1,
		Size = UDim2.new(1, 0, 0, WAVE_HEIGHT + RULER_HEIGHT),
		[Children] = Child({
			scope:New("TextButton")({
				Name = "Wave",
				AutoButtonColor = false,
				Text = "",
				Size = UDim2.new(1, 0, 0, WAVE_HEIGHT),
				BackgroundColor3 = colors.Strip,
				ClipsDescendants = true,
				-- A click on the wave moves the playhead there
				[OnEvent("MouseButton1Down")] = function()
					local at = timeAt(props.Drag.mouseX())
					each(function(player)
						player.TimePosition = at
					end)
				end,
				[Children] = Child({
					scope:New("UICorner")({ CornerRadius = UDim.new(0, 6) }),
					scope:New("UIStroke")({ Color = colors.Line }),
					-- The middle line the bars are mirrored round
					scope:New("Frame")({
						Name = "Middle",
						BorderSizePixel = 0,
						AnchorPoint = Vector2.new(0, 0.5),
						Position = UDim2.fromScale(0, 0.5),
						Size = UDim2.new(1, 0, 0, 1),
						BackgroundColor3 = colors.Line,
					}),
					-- The loop region, shaded behind the bars; brighter while looping
					scope:New("Frame")({
						Name = "Region",
						ZIndex = 1,
						BorderSizePixel = 0,
						Position = scope:Computed(function(use)
							return UDim2.fromScale(fractionOf(shownFrom(use), use), 0)
						end),
						Size = scope:Computed(function(use)
							return UDim2.fromScale(fractionOf(shownTo(use), use) - fractionOf(shownFrom(use), use), 1)
						end),
						BackgroundColor3 = colors.Select,
						BackgroundTransparency = scope:Computed(function(use)
							return if use(looping) then 0.86 else 0.95
						end),
						Visible = scope:Computed(function(use)
							return use(length) > 0
						end),
					}),
					scope:New("Frame")({
						Name = "Bars",
						ZIndex = 2,
						BackgroundTransparency = 1,
						Size = UDim2.fromScale(1, 1),
						[Children] = bars,
					}),
					handle("From", true),
					handle("To", false),
					-- The playhead: a line with a knob at the top
					scope:New("Frame")({
						Name = "Playhead",
						ZIndex = 5,
						BackgroundTransparency = 1,
						AnchorPoint = Vector2.new(0.5, 0),
						Position = scope:Computed(function(use)
							return UDim2.fromScale(fractionOf(use(position), use), 0)
						end),
						Size = UDim2.new(0, 10, 1, 0),
						Visible = scope:Computed(function(use)
							return use(length) > 0
						end),
						[Children] = Child({
							scope:New("Frame")({
								Name = "Line",
								BorderSizePixel = 0,
								AnchorPoint = Vector2.new(0.5, 0),
								Position = UDim2.fromScale(0.5, 0),
								Size = UDim2.new(0, 2, 1, 0),
								BackgroundColor3 = colors.Text,
							}),
							scope:New("Frame")({
								Name = "Knob",
								BorderSizePixel = 0,
								AnchorPoint = Vector2.new(0.5, 0),
								Position = UDim2.fromScale(0.5, 0),
								Size = UDim2.fromOffset(10, 10),
								BackgroundColor3 = colors.Text,
								[Children] = scope:New("UICorner")({ CornerRadius = UDim.new(1, 0) }),
							}),
						}),
					}),
					scope:New("TextLabel")({
						Name = "Note",
						ZIndex = 6,
						BackgroundTransparency = 1,
						Size = UDim2.fromScale(1, 1),
						Text = scope:Computed(function(use)
							if use(length) <= 0 then
								return if use(asset) ~= "" then "Loading…" else "No asset"
							end
							return use(waveNote)
						end),
						FontFace = Palette.Fonts.Body,
						TextSize = 12,
						TextColor3 = colors.TextQuiet,
					}),
				}),
			}),
			scope:New("Frame")({
				Name = "Ruler",
				BackgroundTransparency = 1,
				Position = UDim2.fromOffset(0, WAVE_HEIGHT + 2),
				Size = UDim2.new(1, 0, 0, RULER_HEIGHT - 2),
				[Children] = ruler,
			}),
		}),
	})
	timeline = timelineFrame :: any

	-- A time box: shows a loop edge, and scrolling it nudges that edge
	local function timeBox(caption: string, isStart: boolean, order: number)
		local function nudge(direction: number)
			local current = peek(region)
			local from, to = math.max(current.Min, 0), math.min(current.Max, peek(length))
			if isStart then
				setRegion(from + direction * NUDGE, to)
			else
				setRegion(from, to + direction * NUDGE)
			end
		end
		return scope:New("TextLabel")({
			Name = caption,
			LayoutOrder = order,
			Active = true,
			Size = UDim2.fromOffset(120, 26),
			BackgroundColor3 = colors.Key,
			Text = scope:Computed(function(use)
				local seconds = if isStart then shownFrom(use) else shownTo(use)
				return caption .. "  " .. clock(seconds)
			end),
			FontFace = Palette.Fonts.MonoBold,
			TextSize = 12,
			TextColor3 = colors.Text,
			[OnEvent("MouseWheelForward")] = function()
				nudge(1)
			end,
			[OnEvent("MouseWheelBackward")] = function()
				nudge(-1)
			end,
			[Children] = Child({
				scope:New("UICorner")({ CornerRadius = UDim.new(0, 5) }),
				scope:New("UIStroke")({ ApplyStrokeMode = Enum.ApplyStrokeMode.Border, Color = colors.KeyBorder }),
			}),
		})
	end

	local regionRow = row("Region", 3, 26, {
		label("Loop region", 1, colors.TextQuiet, 12, UDim.new(0, 90)),
		timeBox("From", true, 2),
		timeBox("To", false, 3),
		key("Whole", 70, 4, function()
			each(function(player)
				player.LoopRegion = WHOLE
			end)
		end),
		label("Drag a handle · scroll a time · click to seek", 5, colors.TextDim, 11, UDim.new(1, -430)),
	})

	---------------------------------------------------------------------
	-- Content

	local function currentAssets(): { string }
		local joined = peek(assetsKey)
		return if joined == "" then {} else string.split(joined, "\n")
	end

	-- What it plays now: two or more assets are a playlist; one is just its asset
	local function apply(assets: { string }, newMode: string?)
		local players = props.Players()
		local chosen = newMode or peek(mode)
		if #assets >= 2 then
			props.State.SetPlaylist(players, assets, chosen)
		else
			props.State.ClearPlaylist(players)
			each(function(player)
				if #assets == 0 then
					player:Stop()
				end
				player.Asset = assets[1] or ""
			end)
		end
	end

	local modeKeys = {}
	for index, name in playlist.MODES do
		table.insert(
			modeKeys,
			key(
				MODE_NAMES[name],
				80,
				1 + index,
				function()
					local assets = currentAssets()
					if #assets >= 2 then
						apply(assets, name)
					end
				end,
				scope:Computed(function(use)
					local count = #string.split(use(assetsKey), "\n")
					return use(mode) == name and use(assetsKey) ~= "" and count >= 2
				end)
			)
		)
	end

	local contentRow = row("Content", 4, 30, {
		label("Content", 1, colors.TextQuiet, 12, UDim.new(0, 90)),
		modeKeys,
		key("Next", 70, 10, function()
			props.State.NextAsset(props.Players())
		end),
		label(
			scope:Computed(function(use)
				local joined = use(assetsKey)
				local count = if joined == "" then 0 else #string.split(joined, "\n")
				if count <= 1 then
					return "Add a second asset for a playlist: each play picks the next."
				end
				return string.format(
					"%d assets, each play picks the next: %s",
					count,
					string.lower(MODE_NAMES[use(mode)] or "random")
				)
			end),
			11,
			colors.TextDim,
			11,
			UDim.new(1, -500)
		),
	})

	local assetRows = scope:Computed(function(use, innerScope: Scope): Fusion.Child
		local joined = use(assetsKey)
		local assets: { string } = if joined == "" then {} else string.split(joined, "\n")
		local children = {}
		for index, item in assets do
			table.insert(
				children,
				innerScope:New("Frame")({
					Name = "Asset" .. index,
					LayoutOrder = index,
					BackgroundColor3 = if index % 2 == 0 then colors.Strip else colors.Bar,
					Size = UDim2.new(1, 0, 0, 26),
					[Children] = Child({
						innerScope:New("UIListLayout")({
							FillDirection = Enum.FillDirection.Horizontal,
							VerticalAlignment = Enum.VerticalAlignment.Center,
							Padding = UDim.new(0, 8),
							SortOrder = Enum.SortOrder.LayoutOrder,
						}),
						innerScope:New("UIPadding")({ PaddingLeft = UDim.new(0, 10) }),
						innerScope:New("TextLabel")({
							LayoutOrder = 1,
							BackgroundTransparency = 1,
							Size = UDim2.fromOffset(24, 26),
							Text = tostring(index),
							FontFace = Palette.Fonts.MonoBold,
							TextSize = 12,
							TextColor3 = colors.TextQuiet,
						}),
						innerScope:New("TextLabel")({
							LayoutOrder = 2,
							BackgroundTransparency = 1,
							Size = UDim2.fromOffset(240, 26),
							Text = item,
							FontFace = Palette.Fonts.Mono,
							TextSize = 12,
							TextColor3 = innerScope:Computed(function(inner)
								return if inner(asset) == item then colors.Text else colors.TextSoft
							end),
							TextXAlignment = Enum.TextXAlignment.Left,
							TextTruncate = Enum.TextTruncate.AtEnd,
						}),
						innerScope:New("TextLabel")({
							LayoutOrder = 3,
							BackgroundTransparency = 1,
							Size = UDim2.fromOffset(60, 26),
							Text = innerScope:Computed(function(inner)
								return if inner(asset) == item then "● now" else ""
							end),
							FontFace = Palette.Fonts.Bold,
							TextSize = 11,
							TextColor3 = colors.MeterNormal,
							TextXAlignment = Enum.TextXAlignment.Left,
						}),
						innerScope:New("TextButton")({
							Name = "Remove",
							LayoutOrder = 4,
							AutoButtonColor = false,
							Size = UDim2.fromOffset(70, 22),
							BackgroundColor3 = colors.Key,
							Text = "Remove",
							FontFace = Palette.Fonts.Bold,
							TextSize = 11,
							TextColor3 = Color3.fromHex("#FF8A80"),
							[OnEvent("Activated")] = function()
								local list = currentAssets()
								table.remove(list, index)
								apply(list)
							end,
							[Children] = innerScope:New("UICorner")({ CornerRadius = UDim.new(0, 4) }),
						}),
					}),
				})
			)
		end
		if #assets == 0 then
			table.insert(children, label("Nothing to play yet: add an asset id below.", 1, colors.TextQuiet))
		end
		return children
	end)

	local addBox = scope:New("TextBox")({
		Name = "AddAsset",
		LayoutOrder = 6,
		Size = UDim2.fromOffset(320, 28),
		BackgroundColor3 = colors.Key,
		PlaceholderText = "Add an asset id (1234 or rbxassetid://1234), then Enter",
		PlaceholderColor3 = colors.TextDim,
		Text = "",
		ClearTextOnFocus = false,
		FontFace = Palette.Fonts.Mono,
		TextSize = 12,
		TextColor3 = colors.Text,
		TextXAlignment = Enum.TextXAlignment.Left,
		[Children] = Child({
			scope:New("UICorner")({ CornerRadius = UDim.new(0, 5) }),
			scope:New("UIPadding")({ PaddingLeft = UDim.new(0, 8) }),
			scope:New("UIStroke")({ ApplyStrokeMode = Enum.ApplyStrokeMode.Border, Color = colors.KeyBorder }),
		}),
	})
	table.insert(
		scope,
		(addBox :: any).FocusLost:Connect(function(enterPressed)
			if not enterPressed then
				return
			end
			local box = addBox :: any
			local normalized = playlist.normalize(box.Text)
			if not normalized then
				props.State.Complain(string.format("%s isn't an asset id", box.Text))
				return
			end
			local list = currentAssets()
			table.insert(list, normalized)
			apply(list)
			box.Text = ""
		end)
	)

	if props.Controls then
		local controls = props.Controls
		controls.Start = start
		controls.Play = play
		controls.Pause = pause
		controls.Stop = stop
		controls.Loop = toggleLoop
		controls.SetRegion = setRegion
		controls.SetAssets = function(assets: { string }, newMode: string?)
			apply(assets, newMode)
		end
		controls.Next = function()
			props.State.NextAsset(props.Players())
		end
		controls.Read = function()
			return {
				Playing = peek(playing),
				Position = peek(position),
				Length = peek(length),
				Looping = peek(looping),
				Region = { peek(region).Min, peek(region).Max },
				Asset = peek(asset),
				Assets = currentAssets(),
				Mode = peek(mode),
				Waveform = #peek(waveform),
				PlayedBar = peek(playedBar),
				WaveNote = peek(waveNote),
			}
		end
	end

	return scope:New("Frame")({
		Name = "Player",
		LayoutOrder = props.LayoutOrder,
		BackgroundTransparency = 1,
		Size = UDim2.fromScale(1, 1),
		[Children] = Child({
			scope:New("UIListLayout")({ Padding = UDim.new(0, 10), SortOrder = Enum.SortOrder.LayoutOrder }),
			transport,
			timelineFrame,
			regionRow,
			contentRow,
			scope:New("ScrollingFrame")({
				Name = "Assets",
				LayoutOrder = 5,
				BackgroundTransparency = 1,
				BorderSizePixel = 0,
				Size = UDim2.new(1, 0, 0, 110),
				CanvasSize = UDim2.new(),
				AutomaticCanvasSize = Enum.AutomaticSize.Y,
				ScrollingDirection = Enum.ScrollingDirection.Y,
				ScrollBarThickness = 4,
				[Children] = Child({
					scope:New("UIListLayout")({ SortOrder = Enum.SortOrder.LayoutOrder }),
					assetRows,
				}),
			}),
			addBox,
		}),
	})
end

return PlayerPanel
