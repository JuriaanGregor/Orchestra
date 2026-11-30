--!strict
--[[
	The band-coloured EQ for an AudioEqualizer: each band (low shelf, mid band, high shelf) as a line in its own colour,
	the summed curve on top in warm white, a soft fill under the selected band, a live spectrum (RTA) behind, and a
	handle per band to drag. The RTA is a smooth outline over a fill that fades towards the bottom, with a faint peak-hold
	line above it. Up and down is gain; sideways moves the band's edge (MidRange, which the shelves share), or
	the whole mid band.

	The lines are Path2D, Roblox's vector line for UI: smooth and anti-aliased. Path2D has no fill, so the selected
	band's fill is a run of thin frame columns, fine enough to follow the curve. (An EditableImage backdrop was tried and
	looked soft, so frames it is.) The response is approximate (Utility/eqResponse): right in gain and corner
	frequency, approximate in slope.
]]

local Fusion = require(script.Parent.Parent.Parent.DevPackages.Fusion)
local Palette = require(script.Parent.Parent.Palette)
local Fader = require(script.Parent.Fader)

local Dependencies = require(script.Parent.Parent.Parent.Dependencies)
local eqResponse = Dependencies.eqResponse
local spectrumMath = require(script.Parent.Parent.Parent.Util.spectrum)

local Children = Fusion.Children
local Child = Fusion.Child
local OnEvent = Fusion.OnEvent

type Scope = Fusion.Scope<typeof(Fusion)>

export type Values = {
	LowGain: Fusion.StateObject<number>,
	MidGain: Fusion.StateObject<number>,
	HighGain: Fusion.StateObject<number>,
	MidRange: Fusion.StateObject<NumberRange>,
}

export type Props = {
	Values: Values,
	OnSet: (prop: string, value: any) -> (),
	Drag: Fader.Drag,
	Selected: Fusion.Value<string>,
	-- The RTA: per band, low to high, its level and its peak hold as heights from 0 to 1; empty when it's off
	Spectrum: Fusion.StateObject<{ Level: { number }, Peak: { number } }>,
	Bypassed: Fusion.StateObject<boolean>,
	Height: number,
	-- A later layer added or sets this EQ: the handles show it but don't move
	Held: boolean?,
	LayoutOrder: number?,
}

-- The bands, in their colours: green, cyan and orange also differ in lightness
local BANDS = {
	{ Name = "Low", Gain = "LowGain", Color = Color3.fromHex("#5FD08A") },
	{ Name = "Mid", Gain = "MidGain", Color = Color3.fromHex("#4CC3E6") },
	{ Name = "High", Gain = "HighGain", Color = Color3.fromHex("#F28B4C") },
}
local CURVE = Color3.fromHex("#F7EDC8")
local RTA = Color3.fromHex("#B278FF")
local RTA_PEAK = Color3.fromHex("#D9B8FF")

-- The graph shows ±15 dB; the cards below can go further
local RANGE = 15
-- Points per line (a Path2D takes at most 100)
local COLUMNS = 96
-- Thin columns in the selected band's soft fill: fine enough that its edge follows the curve
local FILL_COLUMNS = 200
-- RTA bands: one per curve point
local BARS = COLUMNS
-- The RTA's fill: finer columns, each sampled along the curve, so the fill follows the outline instead of stepping
local RTA_FILL = COLUMNS * 3

local function yOf(decibels: number): number
	return 0.5 - math.clamp(decibels, -RANGE, RANGE) / RANGE * 0.5
end

local function EqGraph(scope: Scope, props: Props): Fusion.Child
	local values = props.Values

	-- The equalizer as eqResponse reads it; flat while bypassed
	local eq = scope:Computed(function(use)
		local range = use(values.MidRange)
		local bypassed = use(props.Bypassed)
		return {
			LowGain = if bypassed then 0 else use(values.LowGain),
			MidGain = if bypassed then 0 else use(values.MidGain),
			HighGain = if bypassed then 0 else use(values.HighGain),
			MidMin = range.Min,
			MidMax = range.Max,
		}
	end)

	-- Every column's band contributions and sum, worked out once per change
	local columns = scope:Computed(function(use)
		local current = use(eq)
		local list = {}
		for index = 1, COLUMNS do
			list[index] = eqResponse.At(current, eqResponse.FrequencyAt((index - 0.5) / COLUMNS))
		end
		return list
	end)

	local graph: GuiObject? = nil
	-- The graph's width in pixels, for columns placed on whole pixels
	local graphSize = scope:Value(Vector2.zero)
	local graphWidth = scope:Computed(function(use): number
		return math.floor(use(graphSize).X)
	end)
	local children: { any } = {}

	local selectedColor = scope:Computed(function(use)
		for _, band in BANDS do
			if band.Name == use(props.Selected) then
				return band.Color
			end
		end
		return BANDS[2].Color
	end)

	-- Grid: 100 Hz, 1 kHz, 10 kHz; ±6 and ±12 dB; 0 dB brighter
	for _, frequency in { 100, 1000, 10000 } do
		table.insert(
			children,
			scope:New("Frame")({
				Name = "Grid" .. frequency,
				Active = false,
				Position = UDim2.fromScale(eqResponse.PositionOf(frequency), 0),
				Size = UDim2.new(0, 1, 1, 0),
				-- Over the fills, so the grid stays in view
				ZIndex = 2,
				BackgroundColor3 = Color3.fromHex("#2A2D33"),
				BorderSizePixel = 0,
			})
		)
	end
	for _, decibels in { -12, -6, 0, 6, 12 } do
		table.insert(
			children,
			scope:New("Frame")({
				Name = "Grid" .. decibels .. "dB",
				Active = false,
				Position = UDim2.fromScale(0, yOf(decibels)),
				Size = UDim2.new(1, 0, 0, 1),
				ZIndex = 2,
				BackgroundColor3 = if decibels == 0 then Color3.fromHex("#4A4E57") else Color3.fromHex("#22252B"),
				BorderSizePixel = 0,
			})
		)
	end

	-- The RTA, behind everything else: a fill that fades towards the bottom, under a smooth outline and a peak line
	-- Solid columns, a colour gradient from the RTA's colour into the graph's background: see-through columns overlap
	-- by a pixel and show as stripes. The grid is drawn over it
	local rtaFade = ColorSequence.new({
		ColorSequenceKeypoint.new(0, RTA:Lerp(Palette.Colors.Track, 0.62)),
		ColorSequenceKeypoint.new(1, Palette.Colors.Track),
	})
	for index = 1, RTA_FILL do
		local x = (index - 0.5) / RTA_FILL
		table.insert(
			children,
			scope:New("Frame")({
				Name = "Rta" .. index,
				Active = false,
				AnchorPoint = Vector2.new(0, 1),
				Position = UDim2.fromScale((index - 1) / RTA_FILL, 1),
				-- A pixel wider than its share, so neighbours meet without a seam
				Size = scope:Computed(function(use)
					local level = use(props.Spectrum).Level
					return UDim2.new(1 / RTA_FILL, 1, spectrumMath.sample(level, x), 0)
				end),
				BackgroundColor3 = Color3.new(1, 1, 1),
				BorderSizePixel = 0,
				[Children] = scope:New("UIGradient")({
					Rotation = 90,
					Color = rtaFade,
				}),
			})
		)
	end

	-- A smooth Path2D through the RTA's points: `pick` gives the heights
	local function rtaLine(
		name: string,
		color: Color3,
		thickness: number,
		transparency: number,
		pick: (any) -> { number }
	)
		local path = scope:New("Path2D")({
			Name = name,
			Color3 = color,
			Thickness = thickness,
			Transparency = transparency,
			ZIndex = 1,
		}) :: Path2D
		local function draw()
			local heights = pick(Fusion.peek(props.Spectrum))
			if #heights == 0 then
				path.Visible = false
				return
			end
			path.Visible = true
			local points = {}
			for index = 1, BARS do
				points[index] = Vector2.new((index - 0.5) / BARS, 1 - (heights[index] or 0))
			end
			local handles = spectrumMath.tangents(points, 0.8)
			local controls = {}
			for index, point in points do
				local handle = handles[index]
				controls[index] = Path2DControlPoint.new(
					UDim2.fromScale(point.X, point.Y),
					UDim2.fromScale(handle.Left.X, handle.Left.Y),
					UDim2.fromScale(handle.Right.X, handle.Right.Y)
				)
			end
			path:SetControlPoints(controls)
		end
		draw()
		table.insert(scope, scope:Observer(props.Spectrum):onChange(draw))
		table.insert(children, path)
	end
	rtaLine("RtaOutline", RTA, 1.5, 0.35, function(value)
		return value.Level
	end)
	rtaLine("RtaPeak", RTA_PEAK, 1, 0.78, function(value)
		return value.Peak
	end)

	-- A soft fill under the selected band only, from the 0 dB line to its share: shows which area you're shaping.
	-- Its own, finer columns, worked out once per change
	local fill = scope:Computed(function(use)
		local current = use(eq)
		local band = use(props.Selected)
		local list = {}
		for index = 1, FILL_COLUMNS do
			local share = (eqResponse.At(current, eqResponse.FrequencyAt((index - 0.5) / FILL_COLUMNS)) :: any)[band]
				or 0
			list[index] = yOf(share)
		end
		return list
	end)
	-- See-through columns on whole pixels: each starts where the one before it ends, from the graph's width, so none
	-- overlap (overlaps show as stripes) and none leave a gap
	for index = 1, FILL_COLUMNS do
		table.insert(
			children,
			scope:New("Frame")({
				Name = "Fill" .. index,
				Active = false,
				Position = scope:Computed(function(use)
					local left = math.floor((index - 1) * use(graphWidth) / FILL_COLUMNS)
					return UDim2.new(0, left, math.min(use(fill)[index], 0.5), 0)
				end),
				Size = scope:Computed(function(use)
					local width = use(graphWidth)
					local left = math.floor((index - 1) * width / FILL_COLUMNS)
					local right = math.floor(index * width / FILL_COLUMNS)
					return UDim2.new(0, right - left, math.abs(use(fill)[index] - 0.5), 0)
				end),
				BackgroundColor3 = selectedColor,
				BackgroundTransparency = 0.8,
				BorderSizePixel = 0,
			})
		)
	end

	-- A Path2D through every column for one value (a band's share, or the sum)
	local function line(
		name: string,
		color: Color3,
		thickness: Fusion.UsedAs<number>,
		zIndex: number,
		pick: (any) -> number
	)
		local path = scope:New("Path2D")({
			Name = name,
			Color3 = color,
			Thickness = thickness,
			ZIndex = zIndex,
		}) :: Path2D
		local function draw()
			local points = {}
			for index, column in Fusion.peek(columns) do
				table.insert(
					points,
					Path2DControlPoint.new(
						UDim2.fromScale((index - 0.5) / COLUMNS, yOf(pick(column))),
						UDim2.new(),
						UDim2.new()
					)
				)
			end
			path:SetControlPoints(points)
		end
		draw()
		table.insert(scope, scope:Observer(columns):onChange(draw))
		table.insert(children, path)
	end

	for _, band in BANDS do
		line(
			band.Name .. "Line",
			band.Color,
			scope:Computed(function(use)
				return if use(props.Selected) == band.Name then 3 else 2
			end),
			2,
			function(column)
				return column[band.Name]
			end
		)
	end
	line("Curve", CURVE, 3, 3, function(column)
		return column.Sum
	end)

	-- Handles: where each band's dot sits (frequency, gain), and what dragging it changes
	local function handleFrequency(name: string, current: any): number
		if name == "Low" then
			return math.sqrt(eqResponse.MinFrequency * current.MidMin)
		elseif name == "High" then
			return math.sqrt(current.MidMax * eqResponse.MaxFrequency)
		end
		return math.sqrt(current.MidMin * current.MidMax)
	end

	local function dragHandle(name: string, gainProp: string)
		props.Selected:set(name)
		props.Drag.beginPoint(function(x, y)
			local frame = graph :: GuiObject
			local fx = (x - frame.AbsolutePosition.X) / frame.AbsoluteSize.X
			local fy = (y - frame.AbsolutePosition.Y) / frame.AbsoluteSize.Y
			local gain = math.clamp((0.5 - fy) / 0.5 * RANGE, -RANGE, 10)
			props.OnSet(gainProp, math.round(gain * 10) / 10)

			local range = Fusion.peek(values.MidRange)
			local frequency = eqResponse.FrequencyAt(fx)
			local low, high = range.Min, range.Max
			if name == "Low" then
				low = math.clamp(frequency * frequency / eqResponse.MinFrequency, 20, high * 0.8)
			elseif name == "High" then
				high = math.clamp(frequency * frequency / eqResponse.MaxFrequency, low * 1.25, 20000)
			else
				local spread = math.sqrt(high / low)
				local center = math.clamp(frequency, 20 * spread, 20000 / spread)
				low, high = center / spread, center * spread
			end
			props.OnSet("MidRange", NumberRange.new(math.round(low), math.round(high)))
		end, function() end)
	end

	for _, band in BANDS do
		table.insert(
			children,
			scope:New("TextButton")({
				Name = band.Name .. "Handle",
				Text = "",
				AutoButtonColor = false,
				AnchorPoint = Vector2.new(0.5, 0.5),
				Position = scope:Computed(function(use)
					local current = use(eq)
					local gain = (current :: any)[band.Gain]
					return UDim2.fromScale(eqResponse.PositionOf(handleFrequency(band.Name, current)), yOf(gain))
				end),
				Size = scope:Computed(function(use)
					return if use(props.Selected) == band.Name
						then UDim2.fromOffset(20, 20)
						else UDim2.fromOffset(16, 16)
				end),
				BackgroundColor3 = band.Color,
				BackgroundTransparency = if props.Held then 0.6 else 0,
				ZIndex = 5,
				[OnEvent("InputBegan")] = function(input: InputObject)
					if input.UserInputType == Enum.UserInputType.MouseButton1 and not props.Held then
						dragHandle(band.Name, band.Gain)
					end
				end,
				[OnEvent("InputEnded")] = function(input: InputObject)
					if input.UserInputType == Enum.UserInputType.MouseButton1 then
						props.Drag.finish()
					end
				end,
				[Children] = Child({
					scope:New("UICorner")({ CornerRadius = UDim.new(1, 0) }),
					scope:New("UIStroke")({ Color = Palette.Colors.Track, Thickness = 2 }),
				}),
			})
		)
	end

	-- Frequency and gain labels
	local frequencyMarks: { { At: number, Text: string } } =
		{ { At = 100, Text = "100" }, { At = 1000, Text = "1k" }, { At = 10000, Text = "10k" } }
	for _, mark in frequencyMarks do
		table.insert(
			children,
			scope:New("TextLabel")({
				Name = "Label" .. mark.Text,
				Active = false,
				BackgroundTransparency = 1,
				Position = UDim2.new(eqResponse.PositionOf(mark.At), 4, 1, -16),
				Size = UDim2.fromOffset(40, 14),
				Text = mark.Text,
				FontFace = Palette.Fonts.Mono,
				TextSize = 10,
				TextColor3 = Palette.Colors.TextDim,
				TextXAlignment = Enum.TextXAlignment.Left,
				ZIndex = 4,
			})
		)
	end
	local gainMarks: { { At: number, Text: string } } = {
		{ At = 12, Text = "+12" },
		{ At = 6, Text = "+6" },
		{ At = 0, Text = "0" },
		{ At = -6, Text = "−6" },
		{ At = -12, Text = "−12" },
	}
	for _, mark in gainMarks do
		table.insert(
			children,
			scope:New("TextLabel")({
				Name = "Label" .. mark.Text,
				Active = false,
				BackgroundTransparency = 1,
				AnchorPoint = Vector2.new(1, 1),
				Position = UDim2.new(1, -4, yOf(mark.At), -1),
				Size = UDim2.fromOffset(40, 14),
				Text = mark.Text,
				FontFace = Palette.Fonts.Mono,
				TextSize = 10,
				TextColor3 = Palette.Colors.TextDim,
				TextXAlignment = Enum.TextXAlignment.Right,
				ZIndex = 4,
			})
		)
	end

	local frame = scope:New("Frame")({
		Name = "EqGraph",
		LayoutOrder = props.LayoutOrder,
		Size = UDim2.new(1, 0, 0, props.Height),
		BackgroundColor3 = Palette.Colors.Track,
		ClipsDescendants = true,
		[Fusion.Out("AbsoluteSize")] = graphSize,
		[Children] = Child({
			scope:New("UICorner")({ CornerRadius = UDim.new(0, 6) }),
			scope:New("UIStroke")({ Color = Palette.Colors.Line }),
			children,
		}),
	})
	graph = frame :: GuiObject

	return frame
end

return table.freeze({
	new = EqGraph,
	Bands = BANDS,
	Bars = BARS,
})
