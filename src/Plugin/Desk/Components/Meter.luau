--!strict
--[[
	A vertical level meter in dB: 2 dB segments from -40 to +18 (0 dB is the -18 dBFS reference), green, amber in the
	headroom above 0, red from where Pk lights. The Pk light sits on top and holds for 2 seconds.
]]

local Fusion = require(script.Parent.Parent.Parent.DevPackages.Fusion)
local Palette = require(script.Parent.Parent.Palette)
local Taps = require(script.Parent.Parent.Taps)

local Dependencies = require(script.Parent.Parent.Parent.Dependencies)
local metering = Dependencies.metering

local Children = Fusion.Children
local Child = Fusion.Child

type Scope = Fusion.Scope<typeof(Fusion)>
type UsedAs<T> = Fusion.UsedAs<T>

export type Props = {
	Reading: Fusion.StateObject<Taps.Reading>,
	-- Drawn faded: muted, or quiet because something else is soloed
	Dimmed: UsedAs<boolean>?,
	Height: number,
	Width: number?,
	LayoutOrder: number?,
}

local STEP = 2
local SEGMENTS = math.floor((metering.Level.Max - metering.Level.Min) / STEP)

local function colors(zone: "Normal" | "Warn" | "Clip"): (Color3, Color3)
	local c = Palette.Colors
	if zone == "Clip" then
		return c.MeterClip, c.MeterClipOff
	elseif zone == "Warn" then
		return c.MeterWarn, c.MeterWarnOff
	end
	return c.MeterNormal, c.MeterNormalOff
end

local function Meter(scope: Scope, props: Props): Fusion.Child
	-- How many segments are lit; segments only redraw when this number changes
	local lit = scope:Computed(function(use)
		local rms = use(props.Reading).Rms
		if rms ~= rms or rms <= metering.Level.Min then
			return 0
		end
		return math.clamp(math.ceil((rms - metering.Level.Min) / STEP), 0, SEGMENTS)
	end)
	local peakLit = scope:Computed(function(use)
		return use(props.Reading).PeakLit
	end)

	local segments = {}
	for index = 1, SEGMENTS do
		-- Index 1 is the bottom segment
		local bottom = metering.Level.Min + (index - 1) * STEP
		local on, off = colors(metering.LevelZone(bottom + STEP / 2))
		table.insert(
			segments,
			scope:New("Frame")({
				Name = tostring(bottom),
				LayoutOrder = SEGMENTS - index,
				Size = UDim2.new(1, 0, 1 / SEGMENTS, -2),
				BorderSizePixel = 0,
				BackgroundColor3 = scope:Computed(function(use)
					return if use(lit) >= index then on else off
				end),
			})
		)
	end

	return scope:New("Frame")({
		Name = "Meter",
		LayoutOrder = props.LayoutOrder,
		BackgroundTransparency = 1,
		Size = UDim2.fromOffset(props.Width or 14, props.Height),
		[Children] = Child({
			scope:New("Frame")({
				Name = "Pk",
				Size = UDim2.new(1, 0, 0, 6),
				BorderSizePixel = 0,
				BackgroundColor3 = scope:Computed(function(use)
					return if use(peakLit) then Palette.Colors.MeterClip else Palette.Colors.MeterClipOff
				end),
				[Children] = scope:New("UICorner")({ CornerRadius = UDim.new(0, 2) }),
			}),
			scope:New("CanvasGroup")({
				Name = "Segments",
				BackgroundTransparency = 1,
				Position = UDim2.fromOffset(0, 10),
				Size = UDim2.new(1, 0, 1, -10),
				GroupTransparency = scope:Computed(function(use)
					return if use(props.Dimmed or false) then 0.65 else 0
				end),
				[Children] = Child({
					scope:New("UIListLayout")({
						Padding = UDim.new(0, 2),
						SortOrder = Enum.SortOrder.LayoutOrder,
						VerticalFlex = Enum.UIFlexAlignment.Fill,
					}),
					segments,
				}),
			}),
		}),
	})
end

return Meter
