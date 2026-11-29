--!strict
-- Instance requires: Jest 3.10 doesn't support require-by-string
local JestGlobals = require(game:GetService("ReplicatedStorage").DevPackages.JestGlobals)
local describe, it, expect = JestGlobals.describe, JestGlobals.it, JestGlobals.expect

local eqResponse = require(script.Parent.eqResponse)

local EQ = { LowGain = -4, MidGain = 3.5, HighGain = 2.5, MidMin = 300, MidMax = 3500 }

describe("eqResponse", function()
	it("is each band's gain well inside that band", function()
		expect(eqResponse.At(EQ, 30).Sum).toBeCloseTo(-4, 1)
		expect(eqResponse.At(EQ, 1000).Sum).toBeCloseTo(3.5, 0)
		expect(eqResponse.At(EQ, 18000).Sum).toBeCloseTo(2.5, 1)
	end)

	it("splits the gain halfway at a band edge", function()
		local edge = eqResponse.At(EQ, 300)
		expect(edge.Low).toBeCloseTo(-2, 1)
		expect(edge.Mid).toBeCloseTo(1.75, 1)
	end)

	it("sums the three bands", function()
		local bands = eqResponse.At(EQ, 700)
		expect(bands.Sum).toBeCloseTo(bands.Low + bands.Mid + bands.High, 9)
	end)

	it("is flat when every gain is 0", function()
		local flat = { LowGain = 0, MidGain = 0, HighGain = 0, MidMin = 400, MidMax = 4000 }
		for _, f in { 20, 200, 2000, 20000 } do
			expect(eqResponse.At(flat, f).Sum).toBe(0)
		end
	end)

	it("maps 20 Hz – 20 kHz onto 0 – 1 on a log axis, and back", function()
		expect(eqResponse.PositionOf(20)).toBe(0)
		expect(eqResponse.PositionOf(20000)).toBeCloseTo(1, 9)
		expect(eqResponse.PositionOf(632.456)).toBeCloseTo(0.5, 4)
		expect(eqResponse.FrequencyAt(eqResponse.PositionOf(1234))).toBeCloseTo(1234, 6)
	end)
end)
