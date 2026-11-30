--!strict
--[[
	Inside a source, a source ID, a bus or Main: its signal flow left to right, its inserts, and the selected insert's
	controls. An Equalizer gets the band-coloured EQ graph and band cards; other types get sliders. "+" adds an insert
	at the end. A source ID (every stream of a tagged sound) starts with its Streams: where each stream is, and what reaches
	the listener from it. Its inserts are on every stream, through the edit session like a bus's.

	Processing works at both levels: a bus's (or Main's) inserts change the playing preset through the edit session; a
	source's go into its own channel, which it gets on its first insert. Everything is live only.
]]

local RunService = game:GetService("RunService")

local Fusion = require(script.Parent.Parent.Parent.DevPackages.Fusion)
local Palette = require(script.Parent.Parent.Palette)
local Params = require(script.Parent.Parent.Params)
local Fader = require(script.Parent.Fader)
local Slider = require(script.Parent.Slider)
local EqGraph = require(script.Parent.EqGraph)
local StreamsList = require(script.Parent.StreamsList)
local PlayerPanel = require(script.Parent.PlayerPanel)

local Dependencies = require(script.Parent.Parent.Parent.Dependencies)
local eqResponse = Dependencies.eqResponse
local spectrumMath = require(script.Parent.Parent.Parent.Util.spectrum)

local Children = Fusion.Children
local Child = Fusion.Child
local OnEvent = Fusion.OnEvent
local peek = Fusion.peek

type Scope = Fusion.Scope<typeof(Fusion)>

export type Kind = "Bus" | "Main" | "Channel" | "Source"

export type Props = {
	State: any,
	Taps: any,
	Drag: Fader.Drag,
	-- A bus name, "Main", a source ID, or a source's stream
	Target: any,
	Kind: Kind,
	Name: string,
	-- The bus a source feeds
	Bus: string?,
	Color: Color3,
	-- For a source ID: Locate, and what it marks now
	Locate: any?,
	Locating: Fusion.StateObject<any>?,
	-- For a source without an ID: gives it one (a new one with nil, or joins `id` as a stream), and the IDs on its bus
	OnAssignId: ((id: string?) -> ())?,
	-- The AudioPlayers at the start of a source's layer (every stream's), for the Player panel; read when needed
	Players: (() -> { AudioPlayer })?,
	-- Filled with the Player panel's actions while it's open, for the desk's test hooks
	PlayerControls: { [string]: any }?,
	-- Filled with `Show(view)`, which opens a view inside (an insert's Id, or the Player or Streams view), for the hooks
	ViewControls: { [string]: any }?,
	JoinIds: { { Id: string, Name: string } }?,
	OnBack: () -> (),
}

local RTA_INTERVAL = 0.05
-- The RTA: how fast a band falls back (dB per second), how long a peak holds (seconds), how fast it falls after
local RTA_RELEASE = 30
local RTA_HOLD = 1.2
local RTA_PEAK_RELEASE = 12
-- The dB the RTA shows, bottom to top
local RTA_FLOOR = -90
local RTA_CEILING = -10
-- Spectrum bins run evenly from 0 Hz to the Nyquist frequency (24 kHz at 48 kHz)
local NYQUIST = 24000

-- The Streams view of a source ID, in the insert selection (insert Ids are effect names, so they can't clash)
local STREAMS = "\0streams"
-- The Player panel, the same way
local PLAYER = "\0player"

local function key(
	scope: Scope,
	text: string,
	props: {
		Active: Fusion.UsedAs<boolean>?,
		OnActivated: () -> (),
		Order: number?,
		Width: number?,
		Danger: boolean?,
		-- A red border, over the selection's: the insert is bypassed
		Alert: Fusion.UsedAs<boolean>?,
	}
)
	local colors = Palette.Colors
	local active = props.Active or false
	local alert = props.Alert or false
	return scope:New("TextButton")({
		Name = text,
		LayoutOrder = props.Order,
		AutoButtonColor = false,
		AutomaticSize = if props.Width then Enum.AutomaticSize.None else Enum.AutomaticSize.X,
		Size = UDim2.fromOffset(props.Width or 0, 30),
		BackgroundColor3 = scope:Computed(function(use)
			return if use(active) then colors.SelectFill else colors.Key
		end),
		Text = text,
		FontFace = Palette.Fonts.Bold,
		TextSize = 12,
		TextColor3 = scope:Computed(function(use)
			if props.Danger then
				return Color3.fromHex("#FF8A80")
			end
			return if use(active) then colors.SelectText else colors.TextSoft
		end),
		[OnEvent("Activated")] = props.OnActivated,
		[Children] = Child({
			scope:New("UICorner")({ CornerRadius = UDim.new(0, 5) }),
			scope:New("UIPadding")({ PaddingLeft = UDim.new(0, 10), PaddingRight = UDim.new(0, 10) }),
			scope:New("UIStroke")({
				ApplyStrokeMode = Enum.ApplyStrokeMode.Border,
				Color = scope:Computed(function(use)
					if use(alert) then
						return colors.Bypass
					end
					return if use(active) then colors.Select else colors.KeyBorder
				end),
				Thickness = scope:Computed(function(use)
					return if use(alert) then 2 else 1
				end),
			}),
		}),
	})
end

local function label(
	scope: Scope,
	text: Fusion.UsedAs<string>,
	props: {
		Size: number?,
		Font: Font?,
		Color: Color3?,
		Order: number?,
		Width: UDim?,
		Align: Enum.TextXAlignment?,
	}
)
	return scope:New("TextLabel")({
		LayoutOrder = props.Order,
		BackgroundTransparency = 1,
		Size = UDim2.new(props.Width or UDim.new(0, 0), UDim.new(0, (props.Size or 13) + 6)),
		AutomaticSize = if props.Width then Enum.AutomaticSize.None else Enum.AutomaticSize.X,
		Text = text,
		FontFace = props.Font or Palette.Fonts.Body,
		TextSize = props.Size or 13,
		TextColor3 = props.Color or Palette.Colors.TextSoft,
		TextXAlignment = props.Align or Enum.TextXAlignment.Left,
		TextTruncate = Enum.TextTruncate.AtEnd,
	})
end

local function InsideView(scope: Scope, props: Props): Fusion.Child
	local colors = Palette.Colors
	local state = props.State
	local target = props.Target

	local inserts = state.InsertsOf(scope, target)
	-- Rebuild only when the inserts themselves change, not on every property move
	local insertKey = scope:Computed(function(use): string
		local parts = {}
		for _, insert in use(inserts) do
			table.insert(parts, insert.Id .. ":" .. insert.Effect)
		end
		return table.concat(parts, "|")
	end)

	local selectedInsert = scope:Value("")
	if props.ViewControls then
		props.ViewControls.Show = function(view: string)
			selectedInsert:set(view)
		end
	end
	local rtaOn = scope:Value(true)

	-- Select the first insert, or "+" when there are none, whenever the list changes and the selection is gone
	local function reselect()
		local list = peek(inserts)
		local current = peek(selectedInsert)
		if current == "+" or current == STREAMS or current == PLAYER then
			return
		end
		-- A source ID opens on its streams
		if current == "" and props.Kind == "Source" then
			selectedInsert:set(STREAMS)
			return
		end
		for _, insert in list do
			if insert.Id == current then
				return
			end
		end
		selectedInsert:set(if list[1] then list[1].Id else "+")
	end
	reselect()
	table.insert(scope, scope:Observer(insertKey):onChange(reselect))

	local function findInsert(id: string): any
		for _, insert in peek(inserts) do
			if insert.Id == id then
				return insert
			end
		end
		return nil
	end

	-- Fixed stages before and after the inserts
	local before: { string }, after: { string }
	if props.Kind == "Bus" then
		before, after = { "Sources", "Listener" }, { "Fader", "Trim", "Mute", "→ Main" }
	elseif props.Kind == "Main" then
		before, after = { "All buses" }, { "Master", "Mute", "→ Output" }
	elseif props.Kind == "Source" then
		before, after = {}, { "Fader", "Mute", "→ " .. (props.Bus or "bus") }
	else
		before, after = {}, { "Fader", "Mute", "→ " .. (props.Bus or "bus") }
	end

	local function fixedStage(innerScope: Scope, text: string, order: number)
		return innerScope:New("TextLabel")({
			Name = text,
			LayoutOrder = order,
			AutomaticSize = Enum.AutomaticSize.X,
			Size = UDim2.fromOffset(0, 30),
			BackgroundColor3 = colors.Strip,
			Text = text,
			FontFace = Palette.Fonts.Body,
			TextSize = 12,
			TextColor3 = colors.TextQuiet,
			[Children] = Child({
				innerScope:New("UICorner")({ CornerRadius = UDim.new(0, 5) }),
				innerScope:New("UIPadding")({ PaddingLeft = UDim.new(0, 10), PaddingRight = UDim.new(0, 10) }),
			}),
		})
	end

	local stages = scope:Computed(function(use, innerScope: Scope): Fusion.Child
		use(insertKey)
		local children = {}
		local order = 0

		-- Each insert's live Bypass, read every frame: a bypass from the desk, a preset or the game's code all show
		local bypassedOf: { [string]: Fusion.Value<boolean> } = {}
		local instances: { [string]: Instance } = {}
		for _, insert in peek(inserts) do
			bypassedOf[insert.Id] = innerScope:Value(false)
			instances[insert.Id] = insert.Instance
		end
		table.insert(
			innerScope,
			RunService.Heartbeat:Connect(function()
				for id, value in bypassedOf do
					local instance = instances[id]
					local ok, bypassed = pcall(function()
						return (instance :: any).Bypass == true
					end)
					value:set(ok and bypassed)
				end
			end)
		)

		local function arrow()
			order += 1
			table.insert(children, label(innerScope, "›", { Order = order, Color = colors.TextDim, Size = 14 }))
		end
		for _, text in before do
			order += 1
			table.insert(children, fixedStage(innerScope, text, order))
			arrow()
		end
		-- A source's player, at the start of its layer: what it plays, transport and looping
		if props.Players then
			order += 1
			table.insert(
				children,
				key(innerScope, "Player", {
					Active = innerScope:Computed(function(inner)
						return inner(selectedInsert) == PLAYER
					end),
					OnActivated = function()
						selectedInsert:set(PLAYER)
					end,
					Order = order,
				})
			)
			arrow()
		elseif props.Kind == "Channel" then
			order += 1
			table.insert(children, fixedStage(innerScope, "Stream", order))
			arrow()
		end
		-- A source ID's streams: every one feeds the same chain
		if props.Kind == "Source" then
			order += 1
			table.insert(
				children,
				key(innerScope, "Streams", {
					Active = innerScope:Computed(function(inner)
						return inner(selectedInsert) == STREAMS
					end),
					OnActivated = function()
						selectedInsert:set(STREAMS)
					end,
					Order = order,
				})
			)
			arrow()
		end
		for _, insert in peek(inserts) do
			order += 1
			local id = insert.Id
			table.insert(
				children,
				key(innerScope, id .. " · " .. insert.Effect, {
					Active = innerScope:Computed(function(inner)
						return inner(selectedInsert) == id
					end),
					OnActivated = function()
						selectedInsert:set(id)
					end,
					Order = order,
					Alert = bypassedOf[id],
				})
			)
			arrow()
		end
		order += 1
		table.insert(
			children,
			key(innerScope, "+ Insert", {
				Active = innerScope:Computed(function(inner)
					return inner(selectedInsert) == "+"
				end),
				OnActivated = function()
					selectedInsert:set("+")
				end,
				Order = order,
			})
		)
		for _, text in after do
			arrow()
			order += 1
			table.insert(children, fixedStage(innerScope, text, order))
		end
		return children
	end)

	-- The controls of the selected insert
	local function effectDetail(innerScope: Scope, insert: any): Fusion.Child
		local instance: Instance? = insert.Instance
		if not instance then
			return label(innerScope, "This insert isn't in the running mix yet.", { Color = colors.TextQuiet })
		end
		local live = instance :: any

		-- Live values, read every frame; a change shows straight away and goes out on the next frame
		local values: { [string]: Fusion.Value<any> } = {}
		local function valueOf(prop: string): Fusion.Value<any>
			local existing = values[prop]
			if existing then
				return existing
			end
			local value = innerScope:Value(live[prop])
			values[prop] = value
			return value
		end
		local function set(prop: string, value: any)
			valueOf(prop):set(value)
			state.SetInsertProp(target, insert.Id, prop, value)
		end
		local held: { [string]: number } = {}
		local function setHeld(prop: string, value: any)
			-- Hold what we just set for a moment, so reading back doesn't flicker to the old value
			held[prop] = os.clock()
			set(prop, value)
		end
		table.insert(
			innerScope,
			RunService.Heartbeat:Connect(function()
				local now = os.clock()
				for prop, value in values do
					if not held[prop] or now - held[prop] > 0.25 then
						local ok, current = pcall(function()
							return live[prop]
						end)
						if ok then
							value:set(current)
						end
					end
				end
			end)
		)

		local bypassed = valueOf("Bypass")
		local heldBy: string? = insert.HeldBy
		local heldProps: { [string]: string } = insert.HeldProps or {}
		local bypassHeld = heldBy or heldProps.Bypass
		local header = innerScope:New("Frame")({
			Name = "InsertHeader",
			LayoutOrder = 1,
			BackgroundTransparency = 1,
			Size = UDim2.new(1, 0, 0, 30),
			[Children] = Child({
				innerScope:New("UIListLayout")({
					FillDirection = Enum.FillDirection.Horizontal,
					VerticalAlignment = Enum.VerticalAlignment.Center,
					Padding = UDim.new(0, 8),
					SortOrder = Enum.SortOrder.LayoutOrder,
				}),
				label(innerScope, insert.Id, { Font = Palette.Fonts.Bold, Size = 15, Color = colors.Text, Order = 1 }),
				label(
					innerScope,
					insert.Effect .. (if insert.AddedBy then " · added by " .. insert.AddedBy else ""),
					{
						Color = colors.TextQuiet,
						Order = 2,
					}
				),
				-- Bypass: a key of its own, like the strip's Mute: grey when the insert is in, red when bypassed
				innerScope:New("TextButton")({
					Name = "Bypass",
					LayoutOrder = 3,
					AutoButtonColor = false,
					Size = UDim2.fromOffset(84, 28),
					BackgroundColor3 = innerScope:Computed(function(use)
						return if use(bypassed) then colors.Bypass else colors.Key
					end),
					Text = "Bypass",
					FontFace = Palette.Fonts.Bold,
					TextSize = 13,
					TextColor3 = innerScope:Computed(function(use)
						if bypassHeld then
							return colors.TextDim
						end
						return if use(bypassed) then Color3.new(1, 1, 1) else colors.TextSoft
					end),
					[OnEvent("Activated")] = function()
						if not bypassHeld then
							setHeld("Bypass", not peek(bypassed))
						end
					end,
					[Children] = Child({
						innerScope:New("UICorner")({ CornerRadius = UDim.new(0, 5) }),
						innerScope:New("UIStroke")({
							ApplyStrokeMode = Enum.ApplyStrokeMode.Border,
							Color = innerScope:Computed(function(use)
								return if use(bypassed) then colors.Bypass else colors.KeyBorder
							end),
						}),
					}),
				}),
				if heldBy
					then label(innerScope, "From " .. heldBy .. ", a later layer: change it there", {
						Color = colors.Changed,
						Order = 4,
					})
					else key(innerScope, "Remove", {
						OnActivated = function()
							state.RemoveInsert(target, insert.Id)
						end,
						Order = 4,
						Danger = true,
					}),
			}),
		})

		-- TODO: the other effects are a plain list of sliders for now. Each one still needs its own look, the way the
		-- Equalizer has its band-coloured graph and band cards.
		if instance.ClassName ~= "AudioEqualizer" then
			local rows: { any } = { header }
			for index, param in Params.ForInstance(instance) do
				table.insert(
					rows,
					Slider(innerScope, {
						Param = param,
						Value = valueOf(param.Name),
						OnChange = function(value)
							setHeld(param.Name, value)
						end,
						Drag = props.Drag,
						Color = props.Color,
						HeldBy = heldBy or heldProps[param.Name],
						LayoutOrder = 1 + index,
					})
				)
			end
			return rows
		end

		-- The EQ: graph, then one card per band
		local selectedBand = innerScope:Value("Mid")
		local spectrum = innerScope:Value({ Level = {}, Peak = {} } :: { Level: { number }, Peak: { number } })
		local ballistics = spectrumMath.newBallistics(EqGraph.Bars)
		local analyzer = (props.Taps :: any):spectrum(instance)
		table.insert(innerScope, analyzer)
		local elapsed = 0
		table.insert(
			innerScope,
			RunService.Heartbeat:Connect(function(deltaTime: number)
				elapsed += deltaTime
				if elapsed < RTA_INTERVAL then
					return
				end
				local step = elapsed
				elapsed = 0
				if not peek(rtaOn) then
					if #peek(spectrum).Level > 0 then
						spectrum:set({ Level = {}, Peak = {} })
						ballistics = spectrumMath.newBallistics(EqGraph.Bars)
					end
					return
				end
				local ok, bins = pcall(function()
					return analyzer:GetSpectrum()
				end)
				if not ok or #bins == 0 then
					return
				end
				-- Bands across the log range, a meter's release, and a peak hold
				-- Smoothed a little across frequency, so the top end, with few bins per band, doesn't wriggle
				local bands = spectrumMath.smooth(
					spectrumMath.bands(bins, EqGraph.Bars, eqResponse.MinFrequency, eqResponse.MaxFrequency, NYQUIST),
					2
				)
				spectrumMath.step(ballistics, bands, step, RTA_RELEASE, RTA_HOLD, RTA_PEAK_RELEASE)
				local level, peakLine = {}, {}
				for index = 1, EqGraph.Bars do
					level[index] = spectrumMath.height(ballistics.Level[index], RTA_FLOOR, RTA_CEILING)
					peakLine[index] = spectrumMath.height(ballistics.Peak[index], RTA_FLOOR, RTA_CEILING)
				end
				spectrum:set({ Level = level, Peak = peakLine })
			end)
		)

		local graphValues = {
			LowGain = valueOf("LowGain"),
			MidGain = valueOf("MidGain"),
			HighGain = valueOf("HighGain"),
			MidRange = valueOf("MidRange"),
		}

		local function bandCard(band: any, order: number)
			local gainValue = graphValues[band.Gain]
			local frequencyText = innerScope:Computed(function(use)
				local range: NumberRange = use(graphValues.MidRange)
				local function hz(f: number): string
					return if f >= 1000
						then string.format("%.1f kHz", f / 1000)
						else string.format("%d Hz", math.round(f))
				end
				if band.Name == "Low" then
					return "below " .. hz(range.Min)
				elseif band.Name == "High" then
					return "above " .. hz(range.Max)
				end
				return hz(range.Min) .. " – " .. hz(range.Max)
			end)
			local function nudgeGain(direction: number)
				if heldBy or heldProps[band.Gain] then
					return
				end
				local current: number = peek(gainValue)
				setHeld(band.Gain, math.clamp(current + direction * 0.5, -80, 10))
				selectedBand:set(band.Name)
			end
			local function nudgeFrequency(direction: number)
				if heldBy or heldProps.MidRange then
					return
				end
				local range: NumberRange = peek(graphValues.MidRange)
				local factor = if direction > 0 then 1.06 else 1 / 1.06
				local low, high = range.Min, range.Max
				if band.Name == "Low" then
					low = math.clamp(low * factor, 20, high * 0.8)
				elseif band.Name == "High" then
					high = math.clamp(high * factor, low * 1.25, 20000)
				else
					low, high = math.clamp(low * factor, 20, 20000), math.clamp(high * factor, 20, 20000)
				end
				setHeld("MidRange", NumberRange.new(math.round(low), math.round(high)))
				selectedBand:set(band.Name)
			end
			local function valueBox(text: Fusion.UsedAs<string>, nudge: (number) -> (), boxOrder: number)
				return innerScope:New("TextButton")({
					LayoutOrder = boxOrder,
					AutoButtonColor = false,
					Size = UDim2.new(0.5, -4, 0, 34),
					BackgroundColor3 = colors.Track,
					Text = text,
					FontFace = Palette.Fonts.MonoBold,
					TextSize = 14,
					TextColor3 = colors.Text,
					[OnEvent("Activated")] = function()
						selectedBand:set(band.Name)
					end,
					[OnEvent("MouseEnter")] = function()
						props.Drag.hover(true)
					end,
					[OnEvent("MouseLeave")] = function()
						props.Drag.hover(false)
					end,
					[OnEvent("MouseWheelForward")] = function()
						nudge(1)
					end,
					[OnEvent("MouseWheelBackward")] = function()
						nudge(-1)
					end,
					[Children] = Child({
						innerScope:New("UICorner")({ CornerRadius = UDim.new(0, 5) }),
						innerScope:New("UIStroke")({ Color = band.Color, Thickness = 2 }),
					}),
				})
			end
			return innerScope:New("Frame")({
				Name = band.Name,
				LayoutOrder = order,
				Size = UDim2.new(1 / 3, -6, 1, 0),
				BackgroundColor3 = innerScope:Computed(function(use)
					return if use(selectedBand) == band.Name then Color3.fromHex("#1F262C") else colors.Bar
				end),
				[Children] = Child({
					innerScope:New("UICorner")({ CornerRadius = UDim.new(0, 6) }),
					innerScope:New("UIStroke")({
						Thickness = 2,
						Color = innerScope:Computed(function(use)
							return if use(selectedBand) == band.Name then band.Color else colors.Line
						end),
					}),
					innerScope:New("UIPadding")({
						PaddingTop = UDim.new(0, 8),
						PaddingBottom = UDim.new(0, 8),
						PaddingLeft = UDim.new(0, 10),
						PaddingRight = UDim.new(0, 10),
					}),
					innerScope:New("UIListLayout")({
						Padding = UDim.new(0, 6),
						SortOrder = Enum.SortOrder.LayoutOrder,
					}),
					label(innerScope, band.Name .. (if band.Name == "Mid" then " band" else " shelf"), {
						Font = Palette.Fonts.Bold,
						Size = 14,
						Color = band.Color,
						Order = 1,
						Width = UDim.new(1, 0),
					}),
					innerScope:New("Frame")({
						LayoutOrder = 2,
						BackgroundTransparency = 1,
						Size = UDim2.new(1, 0, 0, 34),
						[Children] = Child({
							innerScope:New("UIListLayout")({
								FillDirection = Enum.FillDirection.Horizontal,
								Padding = UDim.new(0, 8),
								SortOrder = Enum.SortOrder.LayoutOrder,
							}),
							valueBox(
								innerScope:Computed(function(use)
									return Params.Format(
										{ Name = "", Min = -80, Max = 10, Unit = "dB" },
										use(gainValue)
									)
								end),
								nudgeGain,
								1
							),
							valueBox(frequencyText, nudgeFrequency, 2),
						}),
					}),
				}),
			})
		end

		local cards = {}
		for index, band in EqGraph.Bands do
			table.insert(cards, bandCard(band, index))
		end

		return {
			header :: any,
			EqGraph.new(innerScope, {
				Values = graphValues,
				OnSet = setHeld,
				Drag = props.Drag,
				Selected = selectedBand,
				Spectrum = spectrum,
				Bypassed = bypassed,
				Held = heldBy ~= nil,
				Height = 200,
				LayoutOrder = 2,
			}),
			innerScope:New("Frame")({
				Name = "Bands",
				LayoutOrder = 3,
				BackgroundTransparency = 1,
				Size = UDim2.new(1, 0, 0, 84),
				[Children] = Child({
					innerScope:New("UIListLayout")({
						FillDirection = Enum.FillDirection.Horizontal,
						Padding = UDim.new(0, 9),
						SortOrder = Enum.SortOrder.LayoutOrder,
					}),
					cards,
				}),
			}),
			innerScope:New("Frame")({
				Name = "Notes",
				LayoutOrder = 4,
				BackgroundTransparency = 1,
				Size = UDim2.new(1, 0, 0, 30),
				[Children] = Child({
					innerScope:New("UIListLayout")({
						FillDirection = Enum.FillDirection.Horizontal,
						VerticalAlignment = Enum.VerticalAlignment.Center,
						Padding = UDim.new(0, 10),
						SortOrder = Enum.SortOrder.LayoutOrder,
					}),
					key(innerScope, "RTA", {
						Active = rtaOn,
						OnActivated = function()
							rtaOn:set(not peek(rtaOn))
						end,
						Order = 1,
					}),
					label(
						innerScope,
						"Drag a dot: up and down is gain, sideways moves the band edge. Scroll a value box to nudge it. The curve is approximate.",
						{ Color = colors.TextDim, Size = 11, Order = 2 }
					),
				}),
			}),
		}
	end

	local function addGrid(innerScope: Scope): Fusion.Child
		local buttons = {}
		for index, effect in Params.Addable do
			table.insert(
				buttons,
				key(innerScope, effect, {
					OnActivated = function()
						local existing = {}
						for _, insert in peek(inserts) do
							table.insert(existing, insert.Id)
						end
						local id = state.AddInsert(target, effect, existing, props.Bus, props.Name)
						if id then
							selectedInsert:set(id)
						end
					end,
					Order = index,
					Width = 130,
				})
			)
		end
		return {
			label(innerScope, "Add an insert at the end of " .. props.Name .. "'s chain", {
				Font = Palette.Fonts.Bold,
				Size = 14,
				Color = colors.Text,
				Order = 1,
			}),
			innerScope:New("Frame")({
				Name = "Grid",
				LayoutOrder = 2,
				BackgroundTransparency = 1,
				Size = UDim2.new(1, 0, 0, 120),
				[Children] = Child({
					innerScope:New("UIGridLayout")({
						CellSize = UDim2.fromOffset(130, 30),
						CellPadding = UDim2.fromOffset(8, 8),
						SortOrder = Enum.SortOrder.LayoutOrder,
					}),
					buttons,
				}),
			}),
		}
	end

	local detail = scope:Computed(function(use, innerScope: Scope): Fusion.Child?
		use(insertKey)
		local id = use(selectedInsert)
		if id == "+" then
			return addGrid(innerScope)
		elseif id == PLAYER and props.Players then
			return PlayerPanel(innerScope, {
				State = state,
				Drag = props.Drag,
				Name = props.Name,
				Color = props.Color,
				Players = props.Players,
				Controls = props.PlayerControls,
				LayoutOrder = 1,
			})
		elseif id == STREAMS then
			return StreamsList(innerScope, {
				State = state,
				Taps = props.Taps,
				Id = target,
				Name = props.Name,
				Color = props.Color,
				Locate = props.Locate,
				Locating = props.Locating or innerScope:Value(nil),
				LayoutOrder = 1,
			})
		end
		local insert = findInsert(id)
		if not insert then
			return nil
		end
		return effectDetail(innerScope, insert)
	end)

	local kindText = if props.Kind == "Channel"
		then "Source on " .. (props.Bus or "?")
		elseif props.Kind == "Source" then target .. " on " .. (props.Bus or "?") .. " · every stream"
		elseif props.Kind == "Main" then "The Main layer"
		else "Bus"

	return scope:New("Frame")({
		Name = "Inside",
		-- After its strip
		LayoutOrder = 10,
		BackgroundColor3 = colors.Bar,
		Size = UDim2.new(1, -(Palette.StripWidth + 12), 1, 0),
		[Children] = Child({
			scope:New("UICorner")({ CornerRadius = UDim.new(0, 8) }),
			scope:New("UIStroke")({ Color = colors.Line }),
			scope:New("UIPadding")({
				PaddingTop = UDim.new(0, 12),
				PaddingBottom = UDim.new(0, 12),
				PaddingLeft = UDim.new(0, 14),
				PaddingRight = UDim.new(0, 14),
			}),
			scope:New("UIListLayout")({ Padding = UDim.new(0, 10), SortOrder = Enum.SortOrder.LayoutOrder }),

			scope:New("Frame")({
				Name = "Title",
				LayoutOrder = 1,
				BackgroundTransparency = 1,
				Size = UDim2.new(1, 0, 0, 30),
				[Children] = Child({
					scope:New("UIListLayout")({
						FillDirection = Enum.FillDirection.Horizontal,
						VerticalAlignment = Enum.VerticalAlignment.Center,
						Padding = UDim.new(0, 10),
						SortOrder = Enum.SortOrder.LayoutOrder,
					}),
					key(scope, "‹ Strips", { OnActivated = props.OnBack, Order = 1 }),
					scope:New("Frame")({
						LayoutOrder = 2,
						Size = UDim2.fromOffset(10, 10),
						BackgroundColor3 = props.Color,
						[Children] = scope:New("UICorner")({ CornerRadius = UDim.new(0, 2) }),
					}),
					label(scope, "Inside " .. props.Name, {
						Font = Palette.Fonts.Bold,
						Size = 16,
						Color = colors.Text,
						Order = 3,
					}),
					label(scope, kindText .. " · live only", { Color = colors.TextQuiet, Order = 4 }),
					-- A source without an ID: Assign ID, or join one already on this bus as another stream
					if props.OnAssignId
						then key(scope, "Assign ID", {
							OnActivated = function()
								(props.OnAssignId :: any)(nil)
							end,
							Order = 6,
						}) :: Fusion.Child
						else {},
					(function(): Fusion.Child
						local onAssign = props.OnAssignId
						if not onAssign then
							return {}
						end
						local keys = {}
						local joins: { { Id: string, Name: string } } = props.JoinIds or {}
						for index, join in joins do
							if index > 3 then
								break
							end
							table.insert(
								keys,
								key(scope, "Join " .. join.Name, {
									OnActivated = function()
										onAssign(join.Id)
									end,
									Order = 6 + index,
								})
							)
						end
						return keys
					end)(),
					label(
						scope,
						scope:Computed(function(use)
							local text = use(state.Notice)
							return if text then "⚠ " .. text else ""
						end),
						{ Color = colors.Changed, Order = 5, Size = 12 }
					),
				}),
			}),

			scope:New("ScrollingFrame")({
				Name = "Flow",
				LayoutOrder = 2,
				BackgroundTransparency = 1,
				BorderSizePixel = 0,
				Size = UDim2.new(1, 0, 0, 40),
				CanvasSize = UDim2.new(),
				AutomaticCanvasSize = Enum.AutomaticSize.X,
				ScrollingDirection = Enum.ScrollingDirection.X,
				ScrollBarThickness = 4,
				[Children] = Child({
					scope:New("UIListLayout")({
						FillDirection = Enum.FillDirection.Horizontal,
						VerticalAlignment = Enum.VerticalAlignment.Center,
						Padding = UDim.new(0, 6),
						SortOrder = Enum.SortOrder.LayoutOrder,
					}),
					stages,
				}),
			}),

			scope:New("Frame")({
				Name = "Detail",
				LayoutOrder = 3,
				BackgroundTransparency = 1,
				Size = UDim2.new(1, 0, 1, -100),
				[Children] = Child({
					scope:New("UIListLayout")({ Padding = UDim.new(0, 10), SortOrder = Enum.SortOrder.LayoutOrder }),
					detail,
				}),
			}),
		}),
	})
end

return InsideView
