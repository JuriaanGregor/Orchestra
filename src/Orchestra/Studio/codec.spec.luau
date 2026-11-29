--!strict
-- Instance requires: Jest 3.10 doesn't support require-by-string
local JestGlobals = require(game:GetService("ReplicatedStorage").DevPackages.JestGlobals)
local describe, it, expect = JestGlobals.describe, JestGlobals.it, JestGlobals.expect

local HttpService = game:GetService("HttpService")

local codec = require(script.Parent.codec)

describe("codec", function()
	it("round-trips Roblox values through JSON", function()
		local value = {
			Transition = { Time = 0.5, EasingStyle = Enum.EasingStyle.Quad },
			Props = {
				MidRange = NumberRange.new(400, 4000),
				Offset = Vector2.new(1, 2),
				Position = Vector3.new(1, 2, 3),
				Tint = Color3.new(1, 0.5, 0),
				Limit = math.huge,
				Floor = -math.huge,
			},
			List = { "Glue", "Ceiling" },
			Flag = true,
		}

		local json = HttpService:JSONEncode(codec.encode(value))
		local back = codec.decode(HttpService:JSONDecode(json))

		expect(back.Transition.EasingStyle).toBe(Enum.EasingStyle.Quad)
		expect(back.Props.MidRange).toEqual(NumberRange.new(400, 4000))
		expect(back.Props.Offset).toEqual(Vector2.new(1, 2))
		expect(back.Props.Position).toEqual(Vector3.new(1, 2, 3))
		expect(back.Props.Tint).toEqual(Color3.new(1, 0.5, 0))
		expect(back.Props.Limit).toBe(math.huge)
		expect(back.Props.Floor).toBe(-math.huge)
		expect(back.List).toEqual({ "Glue", "Ceiling" })
		expect(back.Flag).toBe(true)
	end)

	it("tags EnumItems by enum and name", function()
		expect(codec.encode(Enum.EasingDirection.InOut)).toEqual({
			["$type"] = "EnumItem",
			Enum = "EasingDirection",
			Name = "InOut",
		})
	end)

	it("errors on NaN, values it can't encode, and unknown enums", function()
		expect(function()
			codec.encode(0 / 0)
		end).toThrow("Can't encode NaN")

		expect(function()
			codec.encode(UDim2.new())
		end).toThrow("Can't encode a UDim2 value")

		expect(function()
			codec.decode({ ["$type"] = "EnumItem", Enum = "EasingStyle", Name = "Wobbly" })
		end).toThrow("Unknown EnumItem Enum.EasingStyle.Wobbly")
	end)
end)
