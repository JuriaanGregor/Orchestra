--!strict
-- Instance requires: Jest 3.10 doesn't support require-by-string
local JestGlobals = require(game:GetService("ReplicatedStorage").DevPackages.JestGlobals)
local describe, it, expect = JestGlobals.describe, JestGlobals.it, JestGlobals.expect

local volume = require(script.Parent.volume)

describe("volume.ToDecibels", function()
	it("is 0 dB at unity", function()
		expect(volume.ToDecibels(1)).toBe(0)
	end)

	it("is about -6 dB at half amplitude and +6 dB at double", function()
		expect(volume.ToDecibels(0.5)).toBeCloseTo(-6.0206, 3)
		expect(volume.ToDecibels(2)).toBeCloseTo(6.0206, 3)
	end)

	it("keeps boosts positive, up to a fader's maximum of 3", function()
		expect(volume.ToDecibels(3)).toBeCloseTo(9.5424, 3)
	end)

	it("is -infinity for silence", function()
		expect(volume.ToDecibels(0)).toBe(-math.huge)
	end)

	it("adds up along a chain of gains", function()
		local chain = volume.ToDecibels(0.5) + volume.ToDecibels(0.8) + volume.ToDecibels(1.2)
		expect(chain).toBeCloseTo(volume.ToDecibels(0.5 * 0.8 * 1.2), 6)
	end)
end)

describe("volume.FromDecibels", function()
	it("inverts ToDecibels", function()
		for _, linear in { 0.01, 0.25, 0.5, 1, 1.7, 3 } do
			expect(volume.FromDecibels(volume.ToDecibels(linear))).toBeCloseTo(linear, 6)
		end
	end)

	it("gives 0 for -infinity", function()
		expect(volume.FromDecibels(-math.huge)).toBe(0)
	end)
end)

describe("volume.FormatDecibels", function()
	it("shows one decimal with a sign", function()
		expect(volume.FormatDecibels(-6.0206)).toBe("-6.0 dB")
		expect(volume.FormatDecibels(9.5424)).toBe("+9.5 dB")
	end)

	it("shows 0.0 without a sign, also for values that round to it", function()
		expect(volume.FormatDecibels(0)).toBe("0.0 dB")
		expect(volume.FormatDecibels(-0.04)).toBe("0.0 dB")
	end)

	it("shows -∞ for silence and below the floor", function()
		expect(volume.FormatDecibels(-math.huge)).toBe("-∞ dB")
		expect(volume.FormatDecibels(-75, "dBFS", -60)).toBe("-∞ dBFS")
	end)

	it("takes another unit", function()
		expect(volume.FormatDecibels(-18.24, "dBFS")).toBe("-18.2 dBFS")
	end)
end)
