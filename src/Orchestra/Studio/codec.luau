--!strict
--[[
	Makes plain data safe for plugin settings and back. Pure, so it is easy to test.

	`plugin:SetSetting` stores JSON, so Roblox values a preset can hold (EnumItems such as `Enum.EasingStyle.Quad`,
	NumberRange, Vector2, Vector3, Color3) and infinite numbers are written as tagged tables, and read back:

		Enum.EasingStyle.Quad  <->  { ["$type"] = "EnumItem", Enum = "EasingStyle", Name = "Quad" }

	Everything else (strings, booleans, finite numbers, tables of them) passes through.
]]

local TAG = "$type"

local function encode(value: any): any
	local kind = typeof(value)

	if kind == "table" then
		local result = {}
		for key, item in value do
			result[key] = encode(item)
		end
		return result
	elseif kind == "number" then
		if value ~= value then
			error("Can't encode NaN", 0)
		elseif value == math.huge or value == -math.huge then
			return { [TAG] = "number", Value = if value > 0 then "inf" else "-inf" }
		end
		return value
	elseif kind == "string" or kind == "boolean" then
		return value
	elseif kind == "EnumItem" then
		return { [TAG] = "EnumItem", Enum = tostring(value.EnumType), Name = value.Name }
	elseif kind == "NumberRange" then
		return { [TAG] = "NumberRange", Min = value.Min, Max = value.Max }
	elseif kind == "Vector2" then
		return { [TAG] = "Vector2", X = value.X, Y = value.Y }
	elseif kind == "Vector3" then
		return { [TAG] = "Vector3", X = value.X, Y = value.Y, Z = value.Z }
	elseif kind == "Color3" then
		return { [TAG] = "Color3", R = value.R, G = value.G, B = value.B }
	end

	error(string.format("Can't encode a %s value", kind), 0)
end

local function decode(value: any): any
	if typeof(value) ~= "table" then
		return value
	end

	local tag = value[TAG]
	if tag == nil then
		local result = {}
		for key, item in value do
			result[key] = decode(item)
		end
		return result
	elseif tag == "number" then
		return if value.Value == "inf" then math.huge else -math.huge
	elseif tag == "EnumItem" then
		local enum = (Enum :: any)[value.Enum]
		local ok, item = pcall(function()
			return enum[value.Name]
		end)
		if not enum or not ok then
			error(string.format("Unknown EnumItem Enum.%s.%s", tostring(value.Enum), tostring(value.Name)), 0)
		end
		return item
	elseif tag == "NumberRange" then
		return NumberRange.new(value.Min, value.Max)
	elseif tag == "Vector2" then
		return Vector2.new(value.X, value.Y)
	elseif tag == "Vector3" then
		return Vector3.new(value.X, value.Y, value.Z)
	elseif tag == "Color3" then
		return Color3.new(value.R, value.G, value.B)
	end

	error(string.format("Unknown encoded type '%s'", tostring(tag)), 0)
end

return table.freeze({
	encode = encode,
	decode = decode,
})
