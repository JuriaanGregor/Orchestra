--!strict
--[[
	Converts between linear gain and decibels.

	An AudioFader's Volume multiplies the signal's amplitude (measured: 0.5 gives -6.02 dB, 2 gives +6.02 dB), and an
	AudioAnalyzer's RmsLevel / PeakLevel are amplitudes too, with 1 as full scale. Decibels compare power, which goes
	with amplitude squared, so dB = 10 * log10(a^2) = 20 * log10(a).

	Gains multiply along a chain of faders, so their dB values add: 0.5 * 0.8 = 0.4, and -6.02 + -1.94 = -7.96 dB.
	That holds for plain gain stages only; after an EQ, a compressor, a reverb or a bus sum, measure the level instead.
]]

-- Converts a linear gain or amplitude to decibels. 0 (silence) is -math.huge, so callers pick their own floor.
local function toDecibels(linear: number): number
	if linear <= 0 then
		return -math.huge
	end

	return 20 * math.log10(linear)
end

-- Converts decibels to a linear gain or amplitude. -math.huge gives 0.
local function fromDecibels(decibels: number): number
	if decibels == -math.huge then
		return 0
	end

	return 10 ^ (decibels / 20)
end

-- Formats decibels for a readout: "-6.0 dB", "+3.5 dB", "0.0 dB", or "-∞ dB" for silence and anything below `floor`
local function formatDecibels(decibels: number, unit: string?, floor: number?): string
	local suffix = unit or "dB"

	if decibels == -math.huge or (floor and decibels < floor) then
		return "-∞ " .. suffix
	end

	-- Round first, so -0.04 shows as 0.0 rather than -0.0
	local rounded = math.round(decibels * 10) / 10
	if rounded == 0 then
		return "0.0 " .. suffix
	end

	return string.format("%+.1f %s", rounded, suffix)
end

return table.freeze({
	ToDecibels = toDecibels,
	FromDecibels = fromDecibels,
	FormatDecibels = formatDecibels,
})
