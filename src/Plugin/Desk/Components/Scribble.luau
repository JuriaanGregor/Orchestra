--!strict
--[[
	The scribble strip: a backlit display at the top of every strip, always exactly 96 × 112 px. Number and badges on
	top, the name, a display line, and where the signal goes in a band pinned to the bottom, so short text never makes
	it smaller.
]]

local Fusion = require(script.Parent.Parent.Parent.DevPackages.Fusion)
local Palette = require(script.Parent.Parent.Palette)

local Children = Fusion.Children
local Child = Fusion.Child
local OnEvent = Fusion.OnEvent

type Scope = Fusion.Scope<typeof(Fusion)>
type UsedAs<T> = Fusion.UsedAs<T>

export type Props = {
	Number: UsedAs<string>,
	Name: UsedAs<string>,
	Line: UsedAs<string>,
	Destination: UsedAs<string>,
	-- Short badges on the top row, such as "ST" and "3D"
	Badges: UsedAs<{ string }>,
	Color: UsedAs<Color3>,
	Changed: UsedAs<boolean>?,
	-- Clicking the scribble: a bus master's opens that bus. Lights up a little under the mouse
	OnActivated: (() -> ())?,
	LayoutOrder: number?,
}

local function Scribble(scope: Scope, props: Props): Fusion.Child
	local backlight = scope:Computed(function(use)
		return Palette.Backlight(use(props.Color))
	end)
	local fonts = Palette.Fonts

	local function text(name: string, value: UsedAs<string>, font: Font, size: number, order: number, color: any?)
		return scope:New("TextLabel")({
			Name = name,
			LayoutOrder = order,
			BackgroundTransparency = 1,
			Size = UDim2.new(1, 0, 0, size + 4),
			Text = value,
			FontFace = font,
			TextSize = size,
			TextColor3 = color or Palette.Colors.Ink,
			TextXAlignment = Enum.TextXAlignment.Left,
			TextTruncate = Enum.TextTruncate.AtEnd,
		})
	end

	return scope:New("Frame")({
		Name = "Scribble",
		LayoutOrder = props.LayoutOrder,
		Size = UDim2.fromOffset(Palette.ScribbleWidth, Palette.ScribbleHeight),
		BackgroundColor3 = backlight,
		ClipsDescendants = true,

		[Children] = Child({
			scope:New("UICorner")({ CornerRadius = Palette.Corner }),

			-- The whole scribble as one button, over its text
			(function(): Fusion.Child
				local onActivated = props.OnActivated
				if not onActivated then
					return {}
				end
				local hovering = scope:Value(false)
				return scope:New("TextButton")({
					Name = "Open",
					ZIndex = 5,
					AutoButtonColor = false,
					Size = UDim2.fromScale(1, 1),
					BackgroundColor3 = Color3.new(1, 1, 1),
					BackgroundTransparency = scope:Computed(function(use)
						return if use(hovering) then 0.82 else 1
					end),
					Text = "",
					[OnEvent("MouseEnter")] = function()
						hovering:set(true)
					end,
					[OnEvent("MouseLeave")] = function()
						hovering:set(false)
					end,
					[OnEvent("Activated")] = onActivated,
				})
			end)(),

			scope:New("Frame")({
				Name = "Body",
				BackgroundTransparency = 1,
				Size = UDim2.new(1, 0, 1, -24),
				[Children] = Child({
					scope:New("UIPadding")({
						PaddingTop = UDim.new(0, 8),
						PaddingLeft = UDim.new(0, 7),
						PaddingRight = UDim.new(0, 7),
					}),
					scope:New("UIListLayout")({ Padding = UDim.new(0, 4), SortOrder = Enum.SortOrder.LayoutOrder }),

					scope:New("Frame")({
						Name = "Top",
						LayoutOrder = 1,
						BackgroundTransparency = 1,
						Size = UDim2.new(1, 0, 0, 16),
						[Children] = Child({
							text("Number", props.Number, fonts.MonoBold, 11, 1),
							scope:New("Frame")({
								Name = "Badges",
								BackgroundTransparency = 1,
								AnchorPoint = Vector2.new(1, 0),
								Position = UDim2.fromScale(1, 0),
								Size = UDim2.new(0, 60, 1, 0),
								[Children] = Child({
									scope:New("UIListLayout")({
										FillDirection = Enum.FillDirection.Horizontal,
										HorizontalAlignment = Enum.HorizontalAlignment.Right,
										VerticalAlignment = Enum.VerticalAlignment.Center,
										Padding = UDim.new(0, 3),
										SortOrder = Enum.SortOrder.LayoutOrder,
									}),
									scope:Computed(function(use, innerScope: Scope): Fusion.Child?
										if not use(props.Changed or false) then
											return nil
										end
										return innerScope:New("Frame")({
											Name = "Changed",
											LayoutOrder = 0,
											Size = UDim2.fromOffset(8, 8),
											BackgroundColor3 = Color3.fromHex("#B86A00"),
											[Children] = Child({
												innerScope:New("UICorner")({ CornerRadius = UDim.new(1, 0) }),
												innerScope:New("UIStroke")({ Color = Palette.Colors.Ink }),
											}),
										})
									end),
									scope:ForPairs(
										props.Badges,
										function(_use, innerScope: Scope, index: number, badge: string)
											return index,
												innerScope:New("TextLabel")({
													Name = badge,
													LayoutOrder = index,
													AutomaticSize = Enum.AutomaticSize.X,
													Size = UDim2.fromOffset(0, 14),
													BackgroundColor3 = Palette.Colors.Ink,
													BackgroundTransparency = if index == 1 then 0.15 else 1,
													Text = badge,
													FontFace = fonts.MonoBold,
													TextSize = 11,
													TextColor3 = if index == 1 then backlight else Palette.Colors.Ink,
													[Children] = Child({
														innerScope:New("UICorner")({ CornerRadius = UDim.new(0, 3) }),
														innerScope:New("UIPadding")({
															PaddingLeft = UDim.new(0, 4),
															PaddingRight = UDim.new(0, 4),
														}),
														innerScope:New("UIStroke")({
															Color = Palette.Colors.Ink,
															Transparency = if index == 1 then 1 else 0.4,
															ApplyStrokeMode = Enum.ApplyStrokeMode.Border,
														}),
													}),
												})
										end
									),
								}),
							}),
						}),
					}),
					text("Name", props.Name, fonts.Bold, 16, 2),
					text("Line", props.Line, fonts.Mono, 11, 3),
				}),
			}),

			-- Where it goes, pinned to the bottom
			scope:New("TextLabel")({
				Name = "Destination",
				AnchorPoint = Vector2.new(0, 1),
				Position = UDim2.fromScale(0, 1),
				Size = UDim2.new(1, 0, 0, 24),
				BackgroundColor3 = Palette.Colors.Ink,
				BackgroundTransparency = 0.15,
				Text = props.Destination,
				FontFace = fonts.MonoBold,
				TextSize = 11,
				TextColor3 = backlight,
				TextXAlignment = Enum.TextXAlignment.Left,
				[Children] = Child({
					scope:New("UIPadding")({ PaddingLeft = UDim.new(0, 7), PaddingRight = UDim.new(0, 7) }),
				}),
			}),
		}),
	})
end

return Scribble
