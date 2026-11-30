--!strict
-- Instance requires: Jest 3.10 doesn't support require-by-string
local JestGlobals = require(game:GetService("ReplicatedStorage").DevPackages.JestGlobals)
local describe, it, expect = JestGlobals.describe, JestGlobals.it, JestGlobals.expect

local spectrum = require(script.Parent.spectrum)

describe("spectrum.bands", function()
	it("averages the bins in each log band, in dB", function()
		-- 8 bins of 1 kHz each up to 8 kHz; one band per octave from 1 to 8 kHz
		local bins = { 0, 1, 1, 0.5, 0.5, 0.5, 0.5, 0 }
		local bands = spectrum.bands(bins, 3, 1000, 8000, 8000)
		-- 1–2 kHz: the bin starting at 1 kHz (bin 2), 1 → 0 dB
		expect(bands[1]).toBeCloseTo(0, 3)
		-- 2–4 kHz: the bins starting at 2 and 3 kHz (3 and 4) → (1 + 0.25) / 2 = 0.625 power
		expect(bands[2]).toBeCloseTo(10 * math.log10(0.625), 3)
		-- 4–8 kHz: bins 5..8 → (0.25 + 0.25 + 0.25 + 0) / 4
		expect(bands[3]).toBeCloseTo(10 * math.log10(0.1875), 3)
	end)

	it("gives a low band that falls between bins the nearest bin, and silence for no bins", function()
		local bands = spectrum.bands({ 0.1, 0.2 }, 4, 20, 40, 24000)
		for _, value in bands do
			expect(value).toBeCloseTo(20 * math.log10(0.1), 3)
		end
		expect(spectrum.bands({}, 2, 20, 20000, 24000)).toEqual({ spectrum.SILENCE, spectrum.SILENCE })
	end)
end)

describe("spectrum.step", function()
	it("rises at once and falls back at the release rate", function()
		local state = spectrum.newBallistics(1)
		spectrum.step(state, { -10 }, 0.05, 40, 1, 10)
		expect(state.Level[1]).toBe(-10)
		spectrum.step(state, { -60 }, 0.5, 40, 1, 10)
		expect(state.Level[1]).toBeCloseTo(-30, 3)
		spectrum.step(state, { -60 }, 10, 40, 1, 10)
		expect(state.Level[1]).toBe(-60)
	end)

	it("holds the peak, then lets it fall slowly", function()
		local state = spectrum.newBallistics(1)
		spectrum.step(state, { -10 }, 0.05, 40, 1, 10)
		spectrum.step(state, { -50 }, 0.5, 40, 1, 10)
		expect(state.Peak[1]).toBe(-10)
		spectrum.step(state, { -50 }, 1, 40, 1, 10)
		expect(state.Peak[1]).toBeCloseTo(-20, 3)
	end)
end)

describe("spectrum.height and tangents", function()
	it("maps dB between the floor and the ceiling", function()
		expect(spectrum.height(-90, -90, -10)).toBe(0)
		expect(spectrum.height(-50, -90, -10)).toBeCloseTo(0.5, 5)
		expect(spectrum.height(0, -90, -10)).toBe(1)
	end)

	it("points each tangent along its neighbours, and keeps straight lines straight", function()
		local result = spectrum.tangents({ Vector2.new(0, 0), Vector2.new(0.5, 0.5), Vector2.new(1, 1) })
		expect(result[2].Right.X).toBeCloseTo(1 / 6, 5)
		expect(result[2].Right.Y).toBeCloseTo(1 / 6, 5)
		expect(result[2].Left.X).toBeCloseTo(-1 / 6, 5)
	end)
end)

describe("spectrum.smooth and sample", function()
	it("smooths a spike across its neighbours, keeping flat runs flat", function()
		local smoothed = spectrum.smooth({ 0, 0, 4, 0, 0 })
		expect(smoothed).toEqual({ 0, 1, 2, 1, 0 })
		expect(spectrum.smooth({ 3, 3, 3 }, 3)).toEqual({ 3, 3, 3 })
	end)

	it("samples between band centres, and holds at the ends", function()
		local heights = { 0, 1 }
		-- Centres at 0.25 and 0.75
		expect(spectrum.sample(heights, 0.25)).toBeCloseTo(0, 5)
		expect(spectrum.sample(heights, 0.5)).toBeCloseTo(0.5, 5)
		expect(spectrum.sample(heights, 0.75)).toBeCloseTo(1, 5)
		expect(spectrum.sample(heights, 0)).toBeCloseTo(0, 5)
		expect(spectrum.sample(heights, 1)).toBeCloseTo(1, 5)
		expect(spectrum.sample({}, 0.5)).toBe(0)
	end)
end)
