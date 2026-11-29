--!strict
--[[
	An approximate frequency response for an AudioEqualizer, for drawing it: three bands, each with its own share of
	the curve, and their sum.

	AudioEqualizer has a low shelf, a mid band and a high shelf. MidRange (a NumberRange in Hz) is the mid band's
	edges, and also where the shelves turn over. Roblox doesn't document the exact filter shapes, so this blends the
	bands with smooth steps on a log frequency axis: right in gain and corner frequencies, approximate in slope.
]]

export type Equalizer = {
	LowGain: number,
	MidGain: number,
	HighGain: number,
	-- The mid band's edges in Hz
	MidMin: number,
	MidMax: number,
}

export type Bands = {
	Low: number,
	Mid: number,
	High: number,
	Sum: number,
}

-- How sharp the band edges are, per decade of frequency
local STEEPNESS = 7

local MIN_FREQUENCY = 20
local MAX_FREQUENCY = 20000

local function step(x: number): number
	return 1 / (1 + math.exp(-x))
end

-- Each band's contribution in dB at `frequency` (Hz), and their sum
local function at(eq: Equalizer, frequency: number): Bands
	local f = math.log10(math.max(frequency, 1))
	local lowEdge = step((f - math.log10(math.max(eq.MidMin, 1))) * STEEPNESS)
	local highEdge = step((f - math.log10(math.max(eq.MidMax, 1))) * STEEPNESS)

	local low = eq.LowGain * (1 - lowEdge)
	local mid = eq.MidGain * (lowEdge - highEdge)
	local high = eq.HighGain * highEdge

	return { Low = low, Mid = mid, High = high, Sum = low + mid + high }
end

-- The frequency at a position from 0 (20 Hz) to 1 (20 kHz) on a log axis, and back
local function frequencyAt(position: number): number
	return MIN_FREQUENCY * (MAX_FREQUENCY / MIN_FREQUENCY) ^ math.clamp(position, 0, 1)
end

local function positionOf(frequency: number): number
	local f = math.clamp(frequency, MIN_FREQUENCY, MAX_FREQUENCY)
	return math.log(f / MIN_FREQUENCY) / math.log(MAX_FREQUENCY / MIN_FREQUENCY)
end

return table.freeze({
	At = at,
	FrequencyAt = frequencyAt,
	PositionOf = positionOf,
	MinFrequency = MIN_FREQUENCY,
	MaxFrequency = MAX_FREQUENCY,
})
