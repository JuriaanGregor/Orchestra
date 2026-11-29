--!strict
-- Instance requires: Jest 3.10 doesn't support require-by-string
local JestGlobals = require(game:GetService("ReplicatedStorage").DevPackages.JestGlobals)
local describe, it, expect = JestGlobals.describe, JestGlobals.it, JestGlobals.expect

local channelCount = require(script.Parent.channelCount)

local function frames(count: number, make: (index: number) -> number): { number }
	local list = {}
	for index = 1, count do
		list[index] = make(index)
	end
	return list
end

describe("channelCount", function()
	it("calls identical sides mono", function()
		local side = frames(30, function(i)
			return 0.1 + 0.05 * math.sin(i)
		end)
		expect(channelCount.Classify(side, table.clone(side))).toBe("Mono")
	end)

	it("calls sides that differ stereo", function()
		local left = frames(30, function(i)
			return 0.15 + 0.05 * math.sin(i)
		end)
		local right = frames(30, function(i)
			return 0.12 + 0.05 * math.cos(i)
		end)
		expect(channelCount.Classify(left, right)).toBe("Stereo")
	end)

	it("calls one silent side mono", function()
		local left = frames(30, function()
			return 0.2
		end)
		local right = frames(30, function()
			return 0
		end)
		expect(channelCount.Classify(left, right)).toBe("Mono")
	end)

	it("can't tell from silence or too few frames", function()
		local silent = frames(30, function()
			return 0
		end)
		expect(channelCount.Classify(silent, silent)).toBe(nil)

		local short = frames(5, function()
			return 0.2
		end)
		expect(channelCount.Classify(short, short)).toBe(nil)
	end)

	it("ignores silent frames when deciding", function()
		local left = frames(60, function(i)
			return if i <= 30 then 0 else 0.1 + 0.01 * i
		end)
		expect(channelCount.Classify(left, table.clone(left))).toBe("Mono")
	end)
end)
