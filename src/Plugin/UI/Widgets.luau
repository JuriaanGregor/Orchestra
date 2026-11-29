--!strict
--[[
	Small building blocks for the plugin's edit-mode panels (Review, Sources), in Studio's theme.
]]

-- Required directly, not through Dependencies, so its types come along
local Fusion = require(script.Parent.Parent.DevPackages.Fusion)

local ThemeModule = require(script.Parent.Theme)

local Children = Fusion.Children
local Child = Fusion.Child
local OnEvent = Fusion.OnEvent

type Scope = Fusion.Scope<typeof(Fusion)>
type Theme = ThemeModule.Theme

local Color = Enum.StudioStyleGuideColor
local Modifier = Enum.StudioStyleGuideModifier

local function Label(
	scope: Scope,
	theme: Theme,
	props: {
		Text: any,
		Color: any?,
		Font: Font?,
		Size: number?,
		LayoutOrder: number?,
		Width: UDim?,
		Align: Enum.TextXAlignment?,
		Wrap: boolean?,
	}
)
	return scope:New("TextLabel")({
		BackgroundTransparency = 1,
		LayoutOrder = props.LayoutOrder,
		Size = UDim2.new(props.Width or UDim.new(1, 0), UDim.new(0, 0)),
		AutomaticSize = Enum.AutomaticSize.Y,
		Text = props.Text,
		TextColor3 = props.Color or theme.Color(Color.MainText),
		FontFace = props.Font or theme.Fonts.Body,
		TextSize = props.Size or theme.TextSize.Body,
		TextXAlignment = props.Align or Enum.TextXAlignment.Left,
		TextWrapped = if props.Wrap == nil then true else props.Wrap,
		TextTruncate = if props.Wrap == false then Enum.TextTruncate.AtEnd else Enum.TextTruncate.None,
	})
end

local function Button(
	scope: Scope,
	theme: Theme,
	props: {
		Text: string,
		Primary: boolean?,
		LayoutOrder: number?,
		OnActivated: () -> (),
	}
)
	local hovering = scope:Value(false)
	local style = if props.Primary then Color.DialogMainButton else Color.Button
	local textStyle = if props.Primary then Color.DialogMainButtonText else Color.ButtonText

	return scope:New("TextButton")({
		LayoutOrder = props.LayoutOrder,
		AutoButtonColor = false,
		Size = UDim2.fromOffset(0, theme.ButtonHeight),
		AutomaticSize = Enum.AutomaticSize.X,
		BackgroundColor3 = scope:Computed(function(use)
			return use(theme.Color(style, if use(hovering) then Modifier.Hover else Modifier.Default))
		end),
		Text = props.Text,
		TextColor3 = theme.Color(textStyle),
		FontFace = theme.Fonts.Bold,
		TextSize = theme.TextSize.Body,

		[OnEvent("MouseEnter")] = function()
			hovering:set(true)
		end,
		[OnEvent("MouseLeave")] = function()
			hovering:set(false)
		end,
		[OnEvent("Activated")] = props.OnActivated,

		[Children] = Child({
			scope:New("UICorner")({ CornerRadius = theme.Corner }),
			scope:New("UIPadding")({ PaddingLeft = UDim.new(0, 10), PaddingRight = UDim.new(0, 10) }),
			scope:New("UIStroke")({
				ApplyStrokeMode = Enum.ApplyStrokeMode.Border,
				Color = theme.Color(Color.ButtonBorder),
				Transparency = if props.Primary then 1 else 0,
			}),
		}),
	})
end

local function List(scope: Scope, gap: number, horizontal: boolean?)
	return scope:New("UIListLayout")({
		FillDirection = if horizontal then Enum.FillDirection.Horizontal else Enum.FillDirection.Vertical,
		Padding = UDim.new(0, gap),
		SortOrder = Enum.SortOrder.LayoutOrder,
		VerticalAlignment = if horizontal then Enum.VerticalAlignment.Center else Enum.VerticalAlignment.Top,
	})
end

return table.freeze({
	Label = Label,
	Button = Button,
	List = List,
})
