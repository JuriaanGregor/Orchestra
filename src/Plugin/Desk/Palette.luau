--!strict
--[[
	The desk's fixed look, from the Orchestra Desk design canvas: a dark console whatever Studio's theme, colours that
	also differ in lightness, and the sizes every strip shares. Strips and scribble strips are one fixed size
	everywhere; they never shrink to their content.
]]

local function tint(color: Color3, amount: number): Color3
	return color:Lerp(Color3.new(1, 1, 1), amount)
end

local Colors = table.freeze({
	Ground = Color3.fromHex("#16171A"),
	Bar = Color3.fromHex("#1C1E22"),
	Strip = Color3.fromHex("#1F2126"),
	Master = Color3.fromHex("#22252B"),
	Key = Color3.fromHex("#25282E"),
	KeyBorder = Color3.fromHex("#3A3E46"),
	Line = Color3.fromHex("#2C2F36"),
	Track = Color3.fromHex("#0E0F11"),
	Text = Color3.fromHex("#ECEDEF"),
	TextSoft = Color3.fromHex("#C9CCD3"),
	TextQuiet = Color3.fromHex("#A3A7B0"),
	TextDim = Color3.fromHex("#7D828C"),
	Ink = Color3.fromHex("#101113"),
	Cap = Color3.fromHex("#D7DAE0"),
	CapHeld = Color3.fromHex("#8B909A"),
	Unity = Color3.fromHex("#5C616B"),

	Select = Color3.fromHex("#4C8DFF"),
	SelectFill = Color3.fromHex("#1E3560"),
	SelectText = Color3.fromHex("#DCE8FF"),
	Mute = Color3.fromHex("#C93A3F"),
	Solo = Color3.fromHex("#F5C542"),
	-- Locate: its key, and the streams marked in the world when a strip has no colour of its own
	Locate = Color3.fromHex("#4FD1C5"),
	SoloText = Color3.fromHex("#1A1A1A"),
	Changed = Color3.fromHex("#F2A93B"),
	-- A bypassed insert: its Bypass key, and its border in the signal path (the same red as Mute)
	Bypass = Color3.fromHex("#C93A3F"),

	MeterNormal = Color3.fromHex("#3FCF7A"),
	MeterWarn = Color3.fromHex("#F5C542"),
	MeterClip = Color3.fromHex("#FF5A4E"),
	MeterNormalOff = Color3.fromHex("#1B3326"),
	MeterWarnOff = Color3.fromHex("#39331E"),
	MeterClipOff = Color3.fromHex("#3A1F1E"),
})

-- One colour per bus, in bus order; Main is light grey
local BUS_COLORS = {
	Color3.fromHex("#4C8DFF"),
	Color3.fromHex("#9B7BFF"),
	Color3.fromHex("#37C3C9"),
	Color3.fromHex("#F2A93B"),
	Color3.fromHex("#E55FA6"),
	Color3.fromHex("#5FBF6F"),
	Color3.fromHex("#FF8A4C"),
	Color3.fromHex("#B0B6C2"),
}

return table.freeze({
	Colors = Colors,
	BusColor = function(index: number): Color3
		return BUS_COLORS[((index - 1) % #BUS_COLORS) + 1]
	end,
	MainColor = Color3.fromHex("#D7DAE0"),
	-- The backlit scribble strip: a light tint of the strip's colour, so dark text stays readable
	Backlight = function(color: Color3): Color3
		return tint(color, 0.55)
	end,

	Fonts = table.freeze({
		Body = Font.new("rbxasset://fonts/families/GothamSSm.json", Enum.FontWeight.Medium),
		Bold = Font.new("rbxasset://fonts/families/GothamSSm.json", Enum.FontWeight.Bold),
		Mono = Font.new("rbxasset://fonts/families/RobotoMono.json", Enum.FontWeight.Regular),
		MonoBold = Font.new("rbxasset://fonts/families/RobotoMono.json", Enum.FontWeight.Bold),
	}),

	-- Every strip and scribble strip is exactly this size
	StripWidth = 112,
	StripPadding = 8,
	ScribbleWidth = 96,
	ScribbleHeight = 112,
	KeyHeight = 32,
	MeterHeight = 260,
	Gap = 8,
	Corner = UDim.new(0, 6),
})
