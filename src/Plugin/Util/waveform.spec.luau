--!strict
-- Instance requires: Jest 3.10 doesn't support require-by-string
local JestGlobals = require(game:GetService("ReplicatedStorage").DevPackages.JestGlobals)
local describe, it, expect = JestGlobals.describe, JestGlobals.it, JestGlobals.expect

local waveform = require(script.Parent.waveform)

describe("waveform.heights", function()
	it("scales to the loudest sample in dB, so a quiet passage still shows", function()
		local heights = waveform.heights({ 1, 0.1, 0.01 })
		expect(heights[1]).toBeGreaterThan(0.9)
		-- -20 dB on a 42 dB scale is about half height
		expect(heights[2]).toBeGreaterThan(0.4)
		expect(heights[2]).toBeLessThan(0.7)
		expect(heights[3]).toBeGreaterThan(0.05)
	end)

	it("takes negative samples as their size, and gives silence the shortest bar", function()
		local heights = waveform.heights({ -0.5, 0.5 })
		expect(heights[1]).toBeCloseTo(heights[2], 5)
		for _, height in waveform.heights({ 0, 0, 0 }) do
			expect(height).toBeCloseTo(0.06, 5)
		end
	end)
end)

describe("waveform.rulerStep", function()
	it("gives a handful of ticks", function()
		expect(waveform.rulerStep(3)).toBe(0.5)
		expect(waveform.rulerStep(60)).toBe(10)
		expect(waveform.rulerStep(279)).toBe(60)
		expect(waveform.rulerStep(100000)).toBe(600)
	end)
end)
