--!strict
--[[
	Studio's theme colours as Fusion state, so the plugin follows light and dark Studio and updates when the theme
	changes. Sizes and fonts are fixed.
]]

-- Required directly, not through Dependencies, so its types come along
local Fusion = require(script.Parent.Parent.DevPackages.Fusion)

type Scope = Fusion.Scope<typeof(Fusion)>

export type Theme = {
	Color: (style: Enum.StudioStyleGuideColor, modifier: Enum.StudioStyleGuideModifier?) -> Fusion.StateObject<Color3>,
	Fonts: { Body: Font, Bold: Font, Mono: Font },
	TextSize: { Title: number, Body: number, Small: number },
	Padding: number,
	Gap: number,
	Corner: UDim,
	ButtonHeight: number,
}

local function studio(): Studio
	return (settings() :: any).Studio
end

local function Theme(scope: Scope): Theme
	local revision = scope:Value(0)

	table.insert(
		scope,
		studio().ThemeChanged:Connect(function()
			revision:set(Fusion.peek(revision) + 1)
		end)
	)

	local cache: { [string]: Fusion.StateObject<Color3> } = {}

	return {
		Color = function(style, modifier)
			local key = style.Name .. "/" .. (if modifier then modifier.Name else "Default")
			local existing = cache[key]
			if existing then
				return existing
			end

			local color = scope:Computed(function(use)
				use(revision)
				return studio().Theme:GetColor(style, modifier or Enum.StudioStyleGuideModifier.Default)
			end)
			cache[key] = color
			return color
		end,

		Fonts = {
			Body = Font.fromEnum(Enum.Font.SourceSans),
			Bold = Font.fromEnum(Enum.Font.SourceSansBold),
			Mono = Font.fromEnum(Enum.Font.RobotoMono),
		},
		TextSize = { Title = 18, Body = 15, Small = 13 },
		Padding = 10,
		Gap = 6,
		Corner = UDim.new(0, 4),
		ButtonHeight = 24,
	}
end

return Theme
