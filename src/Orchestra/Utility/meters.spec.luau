--!strict
-- Instance requires: Jest 3.10 doesn't support require-by-string
local JestGlobals = require(game:GetService("ReplicatedStorage").DevPackages.JestGlobals)
local describe, it, expect = JestGlobals.describe, JestGlobals.it, JestGlobals.expect

local faderLaw = require(script.Parent.faderLaw)
local metering = require(script.Parent.metering)

describe("faderLaw", function()
	it("puts +9.54 dB (Volume 3) at the top, unity at a quarter, silence at the bottom", function()
		expect(faderLaw.PositionOf(faderLaw.MaxDecibels)).toBe(0)
		expect(faderLaw.PositionOf(0)).toBeCloseTo(0.25, 6)
		expect(faderLaw.PositionOf(-math.huge)).toBe(1)
	end)

	it("clamps above the top", function()
		expect(faderLaw.PositionOf(20)).toBe(0)
	end)

	it("runs down into the tail below -60 dB", function()
		expect(faderLaw.PositionOf(-60)).toBeCloseTo(0.95, 6)
		expect(faderLaw.PositionOf(-75)).toBeCloseTo(0.975, 6)
		expect(faderLaw.PositionOf(-200)).toBe(1)
	end)

	it("goes back and forth between dB and position", function()
		for _, decibels in { 9, 5, 2.5, 0, -3.7, -10, -24, -55, -70 } do
			expect(faderLaw.DecibelsAt(faderLaw.PositionOf(decibels))).toBeCloseTo(decibels, 6)
		end
	end)

	it("reads silence at the bottom and the top at the top", function()
		expect(faderLaw.DecibelsAt(1)).toBe(-math.huge)
		expect(faderLaw.DecibelsAt(0)).toBeCloseTo(faderLaw.MaxDecibels, 6)
	end)

	it("gives more travel per dB near unity than near the bottom", function()
		local nearUnity = faderLaw.PositionOf(-5) - faderLaw.PositionOf(0)
		local nearBottom = faderLaw.PositionOf(-60) - faderLaw.PositionOf(-55)
		expect(nearUnity > nearBottom).toBe(true)
	end)
end)

describe("metering", function()
	it("reads the -18 dBFS reference as 0 dB, and full scale as +18", function()
		expect(metering.FromFullScale(-18)).toBe(0)
		expect(metering.FromFullScale(0)).toBe(18)
	end)

	it("places levels on the meter between -40 and +18", function()
		expect(metering.LevelPosition(-40)).toBe(0)
		expect(metering.LevelPosition(18)).toBe(1)
		expect(metering.LevelPosition(-11)).toBeCloseTo(0.5, 6)
		expect(metering.LevelPosition(-math.huge)).toBe(0)
		expect(metering.LevelPosition(40)).toBe(1)
	end)

	it("turns amber above 0 dB and red from where Pk lights", function()
		expect(metering.LevelZone(-6)).toBe("Normal")
		expect(metering.LevelZone(0)).toBe("Normal")
		expect(metering.LevelZone(3)).toBe("Warn")
		expect(metering.LevelZone(metering.PeakWarning - metering.Reference)).toBe("Clip")
	end)
end)
