--!strict
--[[
	A horizontal parameter slider: the name, the travel, and the value in its unit. Drag it, click the travel to jump,
	or scroll over it (0.5 dB, or 1% of the travel, per notch).
]]

local Fusion = require(script.Parent.Parent.Parent.DevPackages.Fusion)
local Palette = require(script.Parent.Parent.Palette)
local Params = require(script.Parent.Parent.Params)
local Fader = require(script.Parent.Fader)

local Children = Fusion.Children
local Child = Fusion.Child
local OnEvent = Fusion.OnEvent

type Scope = Fusion.Scope<typeof(Fusion)>

export type Props = {
	Param: Params.Param,
	Value: Fusion.StateObject<number>,
	OnChange: (value: number) -> (),
	Drag: Fader.Drag,
	Color: Color3?,
	-- A later layer sets this value: the slider shows it but doesn't move
	HeldBy: string?,
	LayoutOrder: number?,
}

local function Slider(scope: Scope, props: Props): Fusion.Child
	local colors = Palette.Colors
	local param = props.Param
	local track: GuiObject? = nil

	local function valueAtX(x: number): number
		local frame = track :: GuiObject
		return Params.ValueAt(param, (x - frame.AbsolutePosition.X) / frame.AbsoluteSize.X)
	end

	local position = scope:Computed(function(use)
		return Params.PositionOf(param, use(props.Value))
	end)

	local trackButton = scope:New("TextButton")({
		Name = "Travel",
		Text = "",
		AutoButtonColor = false,
		Position = UDim2.fromOffset(130, 9),
		Size = UDim2.new(1, -230, 0, 10),
		BackgroundColor3 = colors.Track,
		[OnEvent("InputBegan")] = function(input: InputObject)
			if input.UserInputType ~= Enum.UserInputType.MouseButton1 or not track or props.HeldBy then
				return
			end
			props.OnChange(valueAtX(props.Drag.mouseX()))
			props.Drag.beginPoint(function(x)
				props.OnChange(valueAtX(x))
			end, function() end)
		end,
		[OnEvent("InputEnded")] = function(input: InputObject)
			if input.UserInputType == Enum.UserInputType.MouseButton1 then
				props.Drag.finish()
			end
		end,
		[OnEvent("MouseEnter")] = function()
			props.Drag.hover(true)
		end,
		[OnEvent("MouseLeave")] = function()
			props.Drag.hover(false)
		end,
		[OnEvent("MouseWheelForward")] = function()
			if not props.HeldBy then
				props.OnChange(Params.Step(param, Fusion.peek(props.Value), 1))
			end
		end,
		[OnEvent("MouseWheelBackward")] = function()
			if not props.HeldBy then
				props.OnChange(Params.Step(param, Fusion.peek(props.Value), -1))
			end
		end,
		[Children] = Child({
			scope:New("UICorner")({ CornerRadius = UDim.new(1, 0) }),
			scope:New("Frame")({
				Name = "Fill",
				Active = false,
				Size = scope:Computed(function(use)
					return UDim2.fromScale(use(position), 1)
				end),
				BackgroundColor3 = if props.HeldBy then colors.CapHeld else props.Color or colors.Select,
				BorderSizePixel = 0,
				[Children] = scope:New("UICorner")({ CornerRadius = UDim.new(1, 0) }),
			}),
			scope:New("Frame")({
				Name = "Knob",
				Active = false,
				AnchorPoint = Vector2.new(0.5, 0.5),
				Position = scope:Computed(function(use)
					return UDim2.fromScale(use(position), 0.5)
				end),
				Size = UDim2.fromOffset(16, 16),
				BackgroundColor3 = colors.Text,
				[Children] = scope:New("UICorner")({ CornerRadius = UDim.new(1, 0) }),
			}),
		}),
	})
	track = trackButton :: GuiObject

	return scope:New("Frame")({
		Name = param.Name,
		LayoutOrder = props.LayoutOrder,
		BackgroundTransparency = 1,
		Size = UDim2.new(1, 0, 0, 28),
		[Children] = Child({
			scope:New("TextLabel")({
				Name = "Name",
				BackgroundTransparency = 1,
				Size = UDim2.new(0, 120, 1, 0),
				Text = if props.HeldBy then param.Name .. " · held by " .. props.HeldBy else param.Name,
				TextTruncate = Enum.TextTruncate.AtEnd,
				FontFace = Palette.Fonts.Body,
				TextSize = 13,
				TextColor3 = colors.TextSoft,
				TextXAlignment = Enum.TextXAlignment.Left,
			}),
			trackButton,
			scope:New("TextLabel")({
				Name = "Value",
				BackgroundTransparency = 1,
				AnchorPoint = Vector2.new(1, 0),
				Position = UDim2.fromScale(1, 0),
				Size = UDim2.new(0, 90, 1, 0),
				Text = scope:Computed(function(use)
					return Params.Format(param, use(props.Value))
				end),
				FontFace = Palette.Fonts.MonoBold,
				TextSize = 12,
				TextColor3 = colors.Text,
				TextXAlignment = Enum.TextXAlignment.Right,
			}),
		}),
	})
end

return Slider
