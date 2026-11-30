--!strict
--[[
	One channel strip, always 112 px wide: the scribble strip, M and S, FX (selects the strip and opens its inserts),
	then the meter with the fader next to it, and the readouts: measured level on the left, fader on the right, both in
	dB. Used for sources, buses and Main alike.
]]

local Fusion = require(script.Parent.Parent.Parent.DevPackages.Fusion)
local Palette = require(script.Parent.Parent.Palette)
local Taps = require(script.Parent.Parent.Taps)
local Scribble = require(script.Parent.Scribble)
local Meter = require(script.Parent.Meter)
local Fader = require(script.Parent.Fader)

local Dependencies = require(script.Parent.Parent.Parent.Dependencies)
local volume = Dependencies.volume

local Children = Fusion.Children
local Child = Fusion.Child
local OnEvent = Fusion.OnEvent

type Scope = Fusion.Scope<typeof(Fusion)>
type UsedAs<T> = Fusion.UsedAs<T>

export type Props = {
	Scribble: Scribble.Props,
	Reading: Fusion.StateObject<Taps.Reading>,
	Decibels: Fusion.StateObject<number>,
	OnFader: (decibels: number) -> (),
	Drag: Fader.Drag,

	Muted: UsedAs<boolean>,
	Soloed: UsedAs<boolean>,
	-- Quiet because something else is soloed
	SoloMuted: UsedAs<boolean>?,
	Selected: UsedAs<boolean>,
	OnMute: () -> (),
	OnSolo: (() -> ())?,
	OnSelect: () -> (),
	FxLabel: UsedAs<string>,
	-- Clicking the scribble: a bus master's opens that bus
	OnScribble: (() -> ())?,
	-- A source with streams in the world: a Locate key next to FX, lit while its streams are marked
	OnLocate: (() -> ())?,
	Locating: UsedAs<boolean>?,

	-- A later layer sets the fader: the name of that layer
	HeldBy: UsedAs<string?>?,
	-- Main and bus masters sit on a slightly lighter strip
	Master: boolean?,
	LayoutOrder: number?,
}

local function Key(
	scope: Scope,
	props: {
		Text: UsedAs<string>,
		Active: UsedAs<boolean>,
		ActiveColor: Color3,
		ActiveText: Color3,
		OnActivated: (() -> ())?,
		LayoutOrder: number,
		Size: UDim2,
		Visible: boolean?,
	}
)
	return scope:New("TextButton")({
		Name = "Key",
		LayoutOrder = props.LayoutOrder,
		Visible = if props.Visible == nil then true else props.Visible,
		AutoButtonColor = false,
		Size = props.Size,
		BackgroundColor3 = scope:Computed(function(use)
			return if use(props.Active) then props.ActiveColor else Palette.Colors.Key
		end),
		Text = props.Text,
		FontFace = Palette.Fonts.Bold,
		TextSize = 13,
		TextColor3 = scope:Computed(function(use)
			return if use(props.Active) then props.ActiveText else Palette.Colors.TextSoft
		end),
		[OnEvent("Activated")] = function()
			if props.OnActivated then
				props.OnActivated()
			end
		end,
		[Children] = Child({
			scope:New("UICorner")({ CornerRadius = UDim.new(0, 5) }),
			scope:New("UIStroke")({
				ApplyStrokeMode = Enum.ApplyStrokeMode.Border,
				Color = scope:Computed(function(use)
					return if use(props.Active) then props.ActiveColor else Palette.Colors.KeyBorder
				end),
			}),
		}),
	})
end

local function ChannelStrip(scope: Scope, props: Props): Fusion.Child
	local colors = Palette.Colors
	local inner = Palette.StripWidth - 2 * Palette.StripPadding

	local levelText = scope:Computed(function(use)
		return (string.gsub(volume.FormatDecibels(use(props.Reading).Rms, "", -40), "%s+$", ""))
	end)
	local faderText = scope:Computed(function(use)
		return volume.FormatDecibels(use(props.Decibels), "dB", -80)
	end)
	local dimmed = scope:Computed(function(use)
		return use(props.Muted) or use(props.SoloMuted or false)
	end)
	local held = scope:Computed(function(use)
		return use(props.HeldBy or nil) ~= nil
	end)

	return scope:New("Frame")({
		Name = "Strip",
		LayoutOrder = props.LayoutOrder,
		Size = UDim2.new(0, Palette.StripWidth, 1, 0),
		BackgroundColor3 = if props.Master then colors.Master else colors.Strip,
		[Children] = Child({
			scope:New("UICorner")({ CornerRadius = UDim.new(0, 8) }),
			scope:New("UIStroke")({
				Thickness = scope:Computed(function(use)
					return if use(props.Selected) then 2 else 1
				end),
				Color = scope:Computed(function(use)
					return if use(props.Selected) then colors.Select else colors.Line
				end),
			}),
			scope:New("UIPadding")({
				PaddingTop = UDim.new(0, Palette.StripPadding),
				PaddingBottom = UDim.new(0, Palette.StripPadding),
				PaddingLeft = UDim.new(0, Palette.StripPadding),
				PaddingRight = UDim.new(0, Palette.StripPadding),
			}),
			scope:New("UIListLayout")({
				Padding = UDim.new(0, Palette.Gap),
				SortOrder = Enum.SortOrder.LayoutOrder,
				HorizontalAlignment = Enum.HorizontalAlignment.Center,
			}),

			Scribble(scope, {
				Number = props.Scribble.Number,
				Name = props.Scribble.Name,
				Line = props.Scribble.Line,
				Destination = props.Scribble.Destination,
				Badges = props.Scribble.Badges,
				Color = props.Scribble.Color,
				Changed = props.Scribble.Changed,
				OnActivated = props.OnScribble,
				LayoutOrder = 1,
			}),

			-- M and S, then FX: the keys under your thumb, on top
			scope:New("Frame")({
				Name = "Keys",
				LayoutOrder = 2,
				BackgroundTransparency = 1,
				Size = UDim2.fromOffset(inner, Palette.KeyHeight),
				[Children] = Child({
					scope:New("UIListLayout")({
						FillDirection = Enum.FillDirection.Horizontal,
						Padding = UDim.new(0, 4),
						SortOrder = Enum.SortOrder.LayoutOrder,
					}),
					Key(scope, {
						Text = "M",
						Active = props.Muted,
						ActiveColor = colors.Mute,
						ActiveText = Color3.new(1, 1, 1),
						OnActivated = props.OnMute,
						LayoutOrder = 1,
						Size = UDim2.fromOffset((inner - 4) / 2, Palette.KeyHeight),
					}),
					Key(scope, {
						Text = "S",
						Active = props.Soloed,
						ActiveColor = colors.Solo,
						ActiveText = colors.SoloText,
						OnActivated = props.OnSolo,
						LayoutOrder = 2,
						Size = UDim2.fromOffset((inner - 4) / 2, Palette.KeyHeight),
						Visible = props.OnSolo ~= nil,
					}),
				}),
			}),
			-- FX, or FX and Locate side by side: the row is the same size either way
			scope:New("Frame")({
				Name = "FxRow",
				LayoutOrder = 3,
				BackgroundTransparency = 1,
				Size = UDim2.fromOffset(inner, Palette.KeyHeight),
				[Children] = Child({
					scope:New("UIListLayout")({
						FillDirection = Enum.FillDirection.Horizontal,
						Padding = UDim.new(0, 4),
						SortOrder = Enum.SortOrder.LayoutOrder,
					}),
					Key(scope, {
						Text = props.FxLabel,
						Active = props.Selected,
						ActiveColor = colors.SelectFill,
						ActiveText = colors.SelectText,
						OnActivated = props.OnSelect,
						LayoutOrder = 1,
						Size = UDim2.fromOffset(if props.OnLocate then (inner - 4) / 2 else inner, Palette.KeyHeight),
					}),
					Key(scope, {
						Text = "LOC",
						Active = props.Locating or false,
						ActiveColor = colors.Locate,
						ActiveText = colors.SoloText,
						OnActivated = props.OnLocate,
						LayoutOrder = 2,
						Size = UDim2.fromOffset((inner - 4) / 2, Palette.KeyHeight),
						Visible = props.OnLocate ~= nil,
					}),
				}),
			}),

			-- Meter and fader, side by side
			scope:New("Frame")({
				Name = "Levels",
				LayoutOrder = 4,
				BackgroundTransparency = 1,
				Size = UDim2.fromOffset(inner, Palette.MeterHeight),
				[Children] = Child({
					Meter(scope, {
						Reading = props.Reading,
						Dimmed = dimmed,
						Height = Palette.MeterHeight,
					}),
					scope:New("Frame")({
						Name = "FaderHolder",
						BackgroundTransparency = 1,
						Position = UDim2.fromOffset(20, 0),
						Size = UDim2.new(1, -20, 1, 0),
						[Children] = Fader(scope, {
							Decibels = props.Decibels,
							Held = held,
							OnChange = props.OnFader,
							Drag = props.Drag,
							Height = Palette.MeterHeight,
						}),
					}),
				}),
			}),

			-- Readouts: level, fader
			scope:New("Frame")({
				Name = "Readouts",
				LayoutOrder = 5,
				BackgroundTransparency = 1,
				Size = UDim2.fromOffset(inner, 14),
				[Children] = Child({
					scope:New("TextLabel")({
						BackgroundTransparency = 1,
						Size = UDim2.fromScale(0.45, 1),
						Text = levelText,
						FontFace = Palette.Fonts.Mono,
						TextSize = 11,
						TextColor3 = colors.TextQuiet,
						TextXAlignment = Enum.TextXAlignment.Left,
					}),
					scope:New("TextLabel")({
						BackgroundTransparency = 1,
						AnchorPoint = Vector2.new(1, 0),
						Position = UDim2.fromScale(1, 0),
						Size = UDim2.fromScale(0.55, 1),
						Text = faderText,
						FontFace = Palette.Fonts.MonoBold,
						TextSize = 11,
						TextColor3 = colors.Text,
						TextXAlignment = Enum.TextXAlignment.Right,
					}),
				}),
			}),

			scope:Computed(function(use, innerScope: Scope): Fusion.Child?
				local by = use(props.HeldBy or nil)
				if not by then
					return nil
				end
				return innerScope:New("TextLabel")({
					Name = "Held",
					LayoutOrder = 6,
					Size = UDim2.fromOffset(inner, 18),
					BackgroundColor3 = Color3.fromHex("#33363D"),
					Text = "Held by " .. by,
					FontFace = Palette.Fonts.Body,
					TextSize = 10,
					TextColor3 = colors.TextSoft,
					TextTruncate = Enum.TextTruncate.AtEnd,
					[Children] = innerScope:New("UICorner")({ CornerRadius = UDim.new(0, 4) }),
				})
			end),
		}),
	})
end

return ChannelStrip
